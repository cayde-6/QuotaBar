import Foundation
import Security

/// Claude Code's own OAuth credentials, as read from the Keychain.
struct ClaudeCredentials: Equatable {
    let accessToken: String
    /// Nil when Claude Code didn't record an expiry; the request then decides.
    let expiresAtMillis: Int64?
}

/// In-memory memo of parsed Keychain items, keyed by account and validated by the item's
/// modification date. Reading an item's data can show a system prompt once Claude Code has
/// rewritten it (macOS drops our access then), so an unchanged item is never read twice.
/// An item without a known modification date is never served from the cache.
struct ClaudeKeychainCache {
    enum Outcome: Equatable {
        case credentials(ClaudeCredentials)
        /// A well-formed item that carries no Claude sign-in (e.g. only MCP OAuth state).
        case signInNeeded
    }

    struct CachedEntry: Equatable {
        let modificationDate: Date
        let outcome: Outcome
    }

    private var entries: [String: CachedEntry] = [:]

    func lookup(account: String, modificationDate: Date?) -> CachedEntry? {
        guard let modificationDate, let entry = entries[account],
              entry.modificationDate == modificationDate else { return nil }
        return entry
    }

    mutating func store(account: String, modificationDate: Date?, outcome: Outcome) {
        guard let modificationDate else { return }
        entries[account] = CachedEntry(modificationDate: modificationDate, outcome: outcome)
    }
}

/// Read-only reader of Claude Code's own OAuth credentials. Never refreshes or stores
/// tokens itself; an expired token is refreshed by the CLI, which the provider may ask to run.
struct ClaudeCredentialsStore {
    /// Lives as long as the store, which the provider keeps between fetches.
    private var keychainCache = ClaudeKeychainCache()

    private static let service = "Claude Code-credentials"

    /// Thrown internally by `readFromKeychain` so `load` can see the raw `OSStatus` and
    /// classify it.
    private struct KeychainLookupFailure: Error {
        let status: OSStatus
    }

    /// True when the next `load` would have to read an item's secret (some listed item is not
    /// answered by the cache). Reads attributes only, so it never prompts.
    func needsSecretRead() -> Bool {
        keychainAccounts(service: Self.service).contains {
            keychainCache.lookup(account: $0.account, modificationDate: $0.modificationDate) == nil
        }
    }

    /// Modification date of the most recently changed item, from attributes only (no prompt).
    func newestKeychainModificationDate() -> Date? {
        keychainAccounts(service: Self.service).compactMap(\.modificationDate).max()
    }

    mutating func load(allowInteraction: Bool) throws -> ClaudeCredentials {
        do {
            return try readFromKeychain()
        } catch let failure as KeychainLookupFailure {
            throw classifyKeychainError(failure.status, allowInteraction: allowInteraction)
        }
    }

    /// Claude Code may leave more than one `Claude Code-credentials` item behind (for
    /// example one per account name, or one that only holds MCP server OAuth state), so
    /// every candidate is tried, newest first, and the first one carrying a Claude sign-in
    /// wins. Listing the items reads attributes only, which never needs a prompt. An item whose
    /// modification date matches the last successful read is answered from `keychainCache`,
    /// so a prompt can only appear after the item actually changed.
    private mutating func readFromKeychain() throws -> ClaudeCredentials {
        let service = Self.service
        let accounts = keychainAccounts(service: service)

        var firstFailure: OSStatus?
        var sawItemWithoutSignIn = false
        for (account, modificationDate) in accounts {
            if let cached = keychainCache.lookup(account: account, modificationDate: modificationDate) {
                switch cached.outcome {
                case .credentials(let credentials):
                    return credentials
                case .signInNeeded:
                    sawItemWithoutSignIn = true
                }
                continue
            }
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
                switch status {
                case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecInteractionRequired:
                    // Declined or not allowed to ask: trying more items would only repeat the
                    // prompt (or the refusal), and this outranks a "no sign-in" item seen earlier.
                    throw KeychainLookupFailure(status: status)
                default:
                    break
                }
                if firstFailure == nil { firstFailure = status }
                continue
            }
            switch Self.parseCredentials(data) {
            case .success(let credentials):
                keychainCache.store(account: account, modificationDate: modificationDate, outcome: .credentials(credentials))
                return credentials
            case .failure(.signInNeeded):
                keychainCache.store(account: account, modificationDate: modificationDate, outcome: .signInNeeded)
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

    /// Account names (with their modification dates, when known) of every item under
    /// `service`, most recently modified first, with the current user's name first among
    /// equals (Claude Code's own convention).
    private func keychainAccounts(service: String) -> [(account: String, modificationDate: Date?)] {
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
        var accounts: [(account: String, modificationDate: Date?)] = []
        for item in sorted {
            let account = (item[kSecAttrAccount as String] as? String) ?? ""
            if !accounts.contains(where: { $0.account == account }) {
                accounts.append((account, item[kSecAttrModificationDate as String] as? Date))
            }
        }
        if accounts.isEmpty, status != errSecItemNotFound {
            // Attribute listing failed for another reason (locked keychain, ...): still try
            // the conventional account so the real status gets reported.
            accounts = [(userName, nil)]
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
