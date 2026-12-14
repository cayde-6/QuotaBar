enum QuotaProvider: String, Sendable, CaseIterable {
    case codex, claude

    var displayName: String { self == .codex ? "CODEX" : "CLAUDE" }

    /// Name of the asset catalog image for this provider's mark.
    var iconName: String { self == .codex ? "CodexMark" : "ClaudeMark" }

    /// True when `error` means "this provider isn't set up on this machine at all",
    /// as opposed to a transient failure (network, keychain prompt, expired token, ...).
    ///
    /// The two providers signal "not installed" differently, hence the asymmetry:
    /// - Codex CLI reports `.cliNotFound` when the binary itself is missing, distinct
    ///   from `.notAuthenticated` (installed but not logged in).
    /// - Claude has no separate "not installed" signal — `.notAuthenticated` is raised
    ///   exactly when the Keychain lookup comes back `errSecItemNotFound`, which for Claude *is*
    ///   "not set up on this machine". Any other Keychain failure (unavailable, denied,
    ///   needs interaction, ...) is classified
    ///   separately and never reaches `.notAuthenticated`.
    func indicatesMissingSetup(_ error: QuotaError) -> Bool {
        switch self {
        case .codex: return error == .cliNotFound
        case .claude: return error == .notAuthenticated
        }
    }
}

/// Why a refresh is happening, which decides what a provider may do on its own.
enum RefreshTrigger: Sendable {
    /// Timer or wake from sleep: nothing the user asked for, so no prompts and no CLI.
    case background
    /// App launch (including login auto-start): a Keychain prompt is allowed, running the
    /// Claude Code CLI is not, since the user did not ask for anything.
    case launch
    /// The Refresh button or re-enabling a provider: the user asked, so both are allowed.
    case userAction

    /// Whether a system Keychain prompt may appear.
    var allowInteraction: Bool { self != .background }
    /// Whether the Claude Code CLI may be run to refresh an expired token. Implies
    /// `allowInteraction`; the reverse is not true (`.launch`).
    var allowCLIRefresh: Bool { self == .userAction }
}
