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

    /// `allowInteraction` controls whether the Keychain read below is allowed to show a
    /// system authentication prompt. Keychain interaction is disabled process-wide by
    /// default (see QuotaBarMain.main()); this temporarily lifts that only for the
    /// duration of this call, and only when the caller says this is one of the two
    /// refreshes a user actually asked for (first launch, manual Refresh) — see
    /// QuotaStore.refresh(userInitiated:). Every other refresh path (timer, wake) passes
    /// false, so a stale/rewritten Keychain item can never pop up a system dialog on its own.
    func fetch(allowInteraction: Bool) async throws -> ProviderQuota {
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
        if credentialsStore.needsSecretRead(),
           ClaudeCLIRefreshPolicy.shouldPreRefresh(newestModification: credentialsStore.newestKeychainModificationDate(), now: Date()) {
            let now = Date()
            if ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: lastCLIRefreshAttempt, now: now, userInitiated: allowInteraction) {
                lastCLIRefreshAttempt = now
                _ = await ClaudeCLITokenRefresher.refresh()
            }
        }

        var credentials = try credentialsStore.load(allowInteraction: allowInteraction)

        if Self.isExpired(credentials) {
            // The CLI only refreshes its token when it runs, which may be hours apart, so
            // ask it to (throttled). QuotaBar still never touches the refresh token.
            let now = Date()
            guard ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: lastCLIRefreshAttempt, now: now, userInitiated: allowInteraction) else {
                throw QuotaError.tokenExpired
            }
            lastCLIRefreshAttempt = now
            _ = await ClaudeCLITokenRefresher.refresh()
            credentials = try credentialsStore.load(allowInteraction: allowInteraction)
            if Self.isExpired(credentials) {
                throw QuotaError.tokenExpired
            }
        }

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
/// access token in Keychain. Output is discarded; every failure just means "not refreshed".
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
