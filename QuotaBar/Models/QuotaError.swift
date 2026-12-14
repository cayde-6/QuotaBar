enum QuotaError: Error, Sendable, Equatable {
    case cliNotFound          // CLI not installed / not found in PATH
    case notAuthenticated     // no credentials / not signed in
    // Credentials exist but hold no Claude sign-in (e.g. only MCP server tokens). Unlike
    // .notAuthenticated this keeps the provider visible, with a hint to sign in again.
    case signInNeeded
    case tokenExpired         // access token expired; a manual Refresh asks the CLI to renew it, background refreshes only report this
    // The CLI was asked to renew the token and it is still expired: only signing in again helps.
    case tokenRefreshFailed
    case unauthorized         // 401/403 from the backend
    case rateLimited          // usage lookup was throttled; automatic retries back off
    case network(String)      // network error / timeout, short description
    case malformedResponse    // body isn't parseable at all (not JSON, truncated, ...)
    // The body parsed, but none of the fields QuotaBar reads are there. Both providers'
    // usage data come from interfaces that aren't a published contract, so this is what a
    // format change on their side looks like — say so, instead of a generic parse error.
    case unsupportedResponse
    case keychainDenied       // user was prompted and explicitly declined Keychain access
    case keychainAccessNeeded // Keychain needs to prompt but interaction wasn't allowed (background refresh)
    case timedOut             // QuotaStore gave up waiting; the call may still be running
    // A failure we couldn't attribute to any of the categories above. Exists so that an
    // unrecognized error still shows up as a visible "!" with a message, instead of being
    // mistaken for one of the specific "not set up on this machine" signals and silently
    // hiding the provider.
    case unexpectedFailure(String)

    var message: String {
        switch self {
        case .cliNotFound: return "Codex CLI not found"
        case .notAuthenticated: return "Not signed in"
        case .signInNeeded: return "Claude Code sign-in not found — run claude, then /login"
        case .tokenExpired: return "Token expired — click Refresh"
        case .tokenRefreshFailed: return "Token expired — run claude to sign in again"
        case .unauthorized: return "Access denied"
        case .rateLimited: return "Usage check rate limited — retrying later"
        case .network(let reason): return "Network: \(reason)"
        case .malformedResponse: return "Unexpected response format"
        case .unsupportedResponse: return "Usage format changed — check for a QuotaBar update"
        case .keychainDenied: return "Keychain access denied"
        case .keychainAccessNeeded: return "Keychain access needed — click Refresh"
        case .timedOut: return "Timed out — still waiting"
        case .unexpectedFailure(let detail): return "Unexpected error: \(detail)"
        }
    }
}
