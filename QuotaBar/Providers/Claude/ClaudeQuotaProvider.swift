import Foundation

/// Reader of Claude Code's own OAuth credentials, used to query the account's
/// usage/rate-limit endpoint. QuotaBar never refreshes or stores tokens itself (it never
/// touches the refresh token); when the access token has expired it can only ask the
/// Claude Code CLI to refresh it (see `ClaudeCLITokenRefresher`) and then re-read Keychain.
actor ClaudeQuotaProvider: QuotaProviding {
    private let timeout: TimeInterval = 20
    static let userAgent = "claude-code/2.1.0"
    // `var`: the store memoizes Keychain reads by modification date (actor isolation keeps it safe).
    private var credentialsStore = ClaudeCredentialsStore()
    private var nextAutomaticAttempt: Date?
    private var lastCLIRefreshAttempt: Date?
    /// The last time the CLI ran, the token was still expired afterwards. Lets a later fetch
    /// that cannot run the CLI (background, launch, throttled) keep saying "sign in again"
    /// instead of "click Refresh". Cleared once a fresh token is read.
    private var lastCLIRefreshFailed = false

    /// The trigger decides two things (see `RefreshTrigger` and QuotaStore.refresh(trigger:)).
    /// `allowInteraction` (launch, manual Refresh) lets the Keychain read below show a system
    /// authentication prompt: interaction is disabled process-wide by default (see
    /// QuotaBarMain.main()) and this lifts it only for the duration of this call, so timer and
    /// wake refreshes can never pop up a dialog on their own. `allowCLIRefresh` (manual Refresh
    /// or re-enabling the provider only, never launch) lets this run the Claude Code CLI to
    /// renew an expired token. It implies `allowInteraction`; the reverse combination
    /// (CLI without interaction) does not exist.
    func fetch(trigger: RefreshTrigger) async throws -> ProviderQuota {
        let allowInteraction = trigger.allowInteraction
        let allowCLIRefresh = trigger.allowCLIRefresh
        // A manual Refresh may retry immediately. Timer and wake refreshes respect
        // the pause without reading credentials or contacting Anthropic again.
        if !allowInteraction, let nextAutomaticAttempt, Date() < nextAutomaticAttempt {
            throw QuotaError.rateLimited
        }

        if allowInteraction {
            setKeychainInteractionAllowed(true)
        }
        defer {
            // Unconditional and unconditionally restores the default-off state, on every
            // exit path (success, thrown error) — never leave interaction enabled.
            if allowInteraction {
                setKeychainInteractionAllowed(false)
            }
        }

        // The CLI rewrites the Keychain item whenever it refreshes, which would make a second
        // read prompt again. So when the item is about to be read for real and is old enough
        // that its token is probably expired, refresh first and read (and prompt) only once.
        // That guarantee holds only on this user-action path: if the token was already expired
        // at app launch, the launch read prompted (the CLI doesn't run then), and a later click
        // can prompt a second time once the CLI has rewritten the item. That is the accepted
        // price of never running the CLI at launch.
        // The CLI runs only on an explicit user action (`allowCLIRefresh`): `claude mcp list`
        // checks the user's remote MCP servers over the network, which must never happen in
        // the background or just because the app launched.
        var ranCLI = false
        if allowCLIRefresh,
           credentialsStore.needsSecretRead(),
           ClaudeCLIRefreshPolicy.shouldPreRefresh(newestModification: credentialsStore.newestKeychainModificationDate(), now: Date()) {
            let now = Date()
            if ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: lastCLIRefreshAttempt, now: now) {
                lastCLIRefreshAttempt = now
                ranCLI = true
                _ = await ClaudeCLITokenRefresher.refresh()
            }
        }

        var credentials = try credentialsStore.load(allowInteraction: allowInteraction)

        if Self.isExpired(credentials) {
            // The CLI only refreshes its token when it runs, which may be hours apart, so on a
            // manual Refresh ask it to (throttled). Launch and background refreshes just report
            // the expiry and wait for the user to click Refresh. QuotaBar still never touches the
            // refresh token.
            //
            // Worst case on this path: one CLI run (20s timeout + 3s kill grace; the throttle
            // forbids a second run in the same fetch) plus the 20s usage request, plus however
            // long the user takes over a Keychain prompt — within QuotaStore's 60s timeout for
            // the Claude refresher.
            let now = Date()
            if !ranCLI, allowCLIRefresh,
               ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: lastCLIRefreshAttempt, now: now) {
                lastCLIRefreshAttempt = now
                ranCLI = true
                _ = await ClaudeCLITokenRefresher.refresh()
                credentials = try credentialsStore.load(allowInteraction: allowInteraction)
            }
            if Self.isExpired(credentials) {
                // "Not tried yet" and "the CLI didn't help" read differently to the user.
                if ranCLI { lastCLIRefreshFailed = true }
                throw lastCLIRefreshFailed ? QuotaError.tokenRefreshFailed : QuotaError.tokenExpired
            }
        }
        lastCLIRefreshFailed = false

        return try await fetchUsage(accessToken: credentials.accessToken)
    }

    private static func isExpired(_ credentials: ClaudeCredentials) -> Bool {
        guard let expiresAtMillis = credentials.expiresAtMillis else { return false }
        return Date(timeIntervalSince1970: TimeInterval(expiresAtMillis) / 1000) <= Date()
    }

    // MARK: - Usage request

    private func fetchUsage(accessToken: String) async throws -> ProviderQuota {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The endpoint belongs to Claude Code and is not a public API; requests that don't
        // identify as Claude Code have been answered with errors or persistent throttling.
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = timeout

        // Ephemeral session: nothing is cached or persisted to disk.
        let session = URLSession(configuration: .ephemeral)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw QuotaError.network(shortNetworkDescription(error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw QuotaError.network("no response")
        }

        guard http.statusCode == 200 else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw QuotaError.unauthorized
            }
            if http.statusCode == 429 {
                let now = Date()
                let delay = ClaudeRetryPolicy.delay(retryAfter: http.value(forHTTPHeaderField: "Retry-After"), now: now)
                nextAutomaticAttempt = now.addingTimeInterval(delay)
                throw QuotaError.rateLimited
            }
            throw QuotaError.network("HTTP \(http.statusCode)")
        }

        nextAutomaticAttempt = nil
        return try ClaudeUsageResponse.parseUsage(data)
    }

    private func shortNetworkDescription(_ error: Error) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case NSURLErrorTimedOut: return "timeout"
        case NSURLErrorNotConnectedToInternet: return "offline"
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorNetworkConnectionLost:
            return "unreachable"
        default: return "request failed"
        }
    }
}

/// Runs `claude mcp list` (no model request) so the Claude Code CLI refreshes its own
/// access token in Keychain. Only ever called for an explicit user action (Refresh button, re-enabling the provider). Output is discarded; every failure just means "not refreshed".
enum ClaudeCLITokenRefresher {
    private static let timeout: TimeInterval = 20
    /// Grace period between SIGTERM and SIGKILL for a process that ignores the former.
    private static let killGrace: TimeInterval = 3
    private static let claudeMissingExitStatus: Int32 = 111

    /// Returns true when the CLI exited successfully. Callers re-read credentials either way.
    static func refresh() async -> Bool {
        let process = Process()
        // Login shell so the user's PATH is available to a GUI app. It is not interactive and does
        // not read ~/.zshrc, so when `claude` is not on PATH, probe the usual install locations.
        let script = #"""
        bin=$(command -v claude 2>/dev/null)
        if [ -z "$bin" ]; then
          for c in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
            if [ -x "$c" ]; then bin="$c"; break; fi
          done
        fi
        [ -n "$bin" ] || exit \#(claudeMissingExitStatus)
        exec "$bin" mcp list
        """#
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", script]
        // Keep project-level MCP configs out of the way.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let timeoutTask = Task {
            try await Task.sleep(for: .seconds(timeout))
            guard process.isRunning else { return }
            process.terminate()
            // SIGTERM can be ignored; without SIGKILL terminationHandler would never fire and the
            // continuation below would hang forever. The task is cancelled only after the process
            // has exited (or never started), so cancellation cannot cut the escalation short.
            try await Task.sleep(for: .seconds(killGrace))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        defer {
            timeoutTask.cancel()
            // Never leak the process, on any exit path (the timeout task owns the SIGKILL escalation).
            if process.isRunning { process.terminate() }
        }

        return await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus == 0)
            }
            do {
                try process.run()
            } catch {
                // terminationHandler never fires when launching fails.
                continuation.resume(returning: false)
            }
        }
    }
}
