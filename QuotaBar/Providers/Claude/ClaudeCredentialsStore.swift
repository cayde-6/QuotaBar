import Foundation
import Security

/// Claude Code's own OAuth credentials, as read from disk or the Keychain.
struct ClaudeCredentials: Equatable {
    let accessToken: String
    /// Nil when Claude Code didn't record an expiry; the request then decides.
    let expiresAtMillis: Int64?
}

/// Read-only reader of Claude Code's own OAuth credentials. Never refreshes or stores
/// tokens itself.
struct ClaudeCredentialsStore {
    /// Thrown internally by `readFromKeychain` so `loadCredentials` can see the raw
    /// `OSStatus` and decide between "not signed in" and "a file elsewhere was malformed".
    private struct KeychainLookupFailure: Error {
        let status: OSStatus
    }

    func load(allowInteraction: Bool) throws -> ClaudeCredentials {
        // A source that exists but fails to parse must not block the fallback chain —
        // e.g. a leftover ~/.claude/.credentials.json in an old format should not hide
        // working credentials that are actually sitting in the Keychain.
        var sawMalformedFile = false

        if let configDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !configDir.isEmpty {
            let url = URL(fileURLWithPath: configDir).appendingPathComponent(".credentials.json")
            if let data = try? Data(contentsOf: url) {
                if case .success(let credentials) = Self.parseCredentials(data) {
                    return credentials
                }
                sawMalformedFile = true
            }
        }

        let homeCredentials = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
        if let data = try? Data(contentsOf: homeCredentials) {
            if case .success(let credentials) = Self.parseCredentials(data) {
                return credentials
            }
            sawMalformedFile = true
        }

        do {
            return try readFromKeychain()
        } catch let failure as KeychainLookupFailure {
            if failure.status == errSecItemNotFound, sawMalformedFile {
                // No item in the Keychain, but a file elsewhere existed and was broken —
                // that's a more useful diagnosis than "not signed in".
                throw QuotaError.malformedResponse
            }
            throw classifyKeychainError(failure.status, allowInteraction: allowInteraction)
        }
    }

    /// Claude Code may leave more than one `Claude Code-credentials` item behind (for
    /// example one per account name, or one that only holds MCP server OAuth state), so
    /// every candidate is tried, newest first, and the first one carrying a Claude sign-in
    /// wins. Listing the items reads attributes only, which never needs a prompt.
    private func readFromKeychain() throws -> ClaudeCredentials {
        let service = "Claude Code-credentials"
        let accounts = keychainAccounts(service: service)

        var firstFailure: OSStatus?
        var sawItemWithoutSignIn = false
        for account in accounts {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data else {
                if firstFailure == nil { firstFailure = status }
                continue
            }
            switch Self.parseCredentials(data) {
            case .success(let credentials):
                return credentials
            case .failure(.signInNeeded):
                sawItemWithoutSignIn = true
            case .failure:
                continue
            }
        }

        if sawItemWithoutSignIn {
            throw QuotaError.signInNeeded
        }
        if let firstFailure {
            throw KeychainLookupFailure(status: firstFailure)
        }
        if !accounts.isEmpty {
            // Every item was readable, but none parsed.
            throw QuotaError.malformedResponse
        }
        throw KeychainLookupFailure(status: errSecItemNotFound)
    }

    /// Account names of every item under `service`, most recently modified first, with the
    /// current user's name first among equals (Claude Code's own convention).
    private func keychainAccounts(service: String) -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        let items = (status == errSecSuccess ? result as? [[String: Any]] : nil) ?? []

        let userName = NSUserName()
        let sorted = items.sorted { lhs, rhs in
            let lhsDate = (lhs[kSecAttrModificationDate as String] as? Date) ?? .distantPast
            let rhsDate = (rhs[kSecAttrModificationDate as String] as? Date) ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return (lhs[kSecAttrAccount as String] as? String) == userName
        }
        var accounts: [String] = []
        for item in sorted {
            let account = (item[kSecAttrAccount as String] as? String) ?? ""
            if !accounts.contains(account) { accounts.append(account) }
        }
        if accounts.isEmpty, status != errSecItemNotFound {
            // Attribute listing failed for another reason (locked keychain, ...): still try
            // the conventional account so the real status gets reported.
            accounts = [userName]
        }
        return accounts
    }

    /// `errSecAuthFailed`/`errSecInteractionNotAllowed`/`errSecInteractionRequired` mean two
    /// different things depending on whether a prompt was even allowed to appear: with
    /// interaction allowed, they mean the user actually declined it (`.keychainDenied`); with
    /// interaction disabled up front, they mean the Keychain has something to ask but wasn't
    /// allowed to ask it (`.keychainAccessNeeded`) — a background refresh hitting this isn't a
    /// denial, it's just not the moment to prompt.
    ///
    /// `.notAuthenticated` now means "hide this provider forever", so it's reserved for
    /// `errSecItemNotFound` — the one status that actually means "there is no entry". Anything
    /// else unrecognized (e.g. `errSecNotAvailable`, `errSecNoSuchKeychain` — the Keychain
    /// itself being unavailable or missing) falls through to `.unexpectedFailure` instead, so a
    /// transient Keychain problem can't be mistaken for "never signed in".
    private func classifyKeychainError(_ status: OSStatus, allowInteraction: Bool) -> QuotaError {
        switch status {
        case errSecItemNotFound:
            return .notAuthenticated
        case errSecAuthFailed, errSecInteractionNotAllowed, errSecInteractionRequired:
            return allowInteraction ? .keychainDenied : .keychainAccessNeeded
        case errSecUserCanceled:
            return .keychainDenied
        default:
            return .unexpectedFailure("Keychain error \(status)")
        }
    }

    /// Parses Claude Code's credential JSON. A valid JSON object without a
    /// `claudeAiOauth` sign-in (Claude Code 2.1 can store only `mcpOAuth` there) is
    /// `.signInNeeded`; anything else that doesn't fit is `.malformedResponse`.
    /// `expiresAt` is accepted as milliseconds, either a number or a numeric string.
    static func parseCredentials(_ data: Data) -> Result<ClaudeCredentials, QuotaError> {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.malformedResponse)
        }
        guard let oauth = object["claudeAiOauth"] as? [String: Any] else {
            return .failure(.signInNeeded)
        }
        guard let accessToken = oauth["accessToken"] as? String, !accessToken.isEmpty else {
            return .failure(.signInNeeded)
        }
        let expiresAt: Int64?
        if let number = oauth["expiresAt"] as? NSNumber {
            expiresAt = number.int64Value
        } else if let string = oauth["expiresAt"] as? String {
            expiresAt = Int64(string) ?? Double(string).map { Int64($0) }
        } else {
            expiresAt = nil
        }
        return .success(ClaudeCredentials(accessToken: accessToken, expiresAtMillis: expiresAt))
    }
}
