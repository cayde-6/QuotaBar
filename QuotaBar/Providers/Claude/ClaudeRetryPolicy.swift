import Foundation

/// Delay automatic usage checks after Anthropic responds with HTTP 429. A zero
/// Retry-After has been observed even when the endpoint keeps rejecting requests.
enum ClaudeRetryPolicy {
    static let minimumPause: TimeInterval = 15 * 60

    static func delay(retryAfter: String?, now: Date) -> TimeInterval {
        guard let value = retryAfter?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return minimumPause
        }

        if let seconds = TimeInterval(value), seconds.isFinite {
            return max(minimumPause, seconds)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        if let date = formatter.date(from: value) {
            return max(minimumPause, date.timeIntervalSince(now))
        }
        return minimumPause
    }
}

/// Throttles asking the Claude Code CLI to refresh an expired access token. Only the
/// Refresh button and re-enabling the provider run the CLI (never app launch or background
/// refreshes), at most once a minute.
enum ClaudeCLIRefreshPolicy {
    static let minimumInterval: TimeInterval = 60
    /// Claude Code access tokens live about 8 hours and the CLI rewrites its Keychain item on
    /// every refresh, so an item untouched for this long most likely holds an expired token.
    static let likelyExpiredAge: TimeInterval = 7 * 3600

    static func shouldAttempt(lastAttempt: Date?, now: Date) -> Bool {
        guard let lastAttempt else { return true }
        return now.timeIntervalSince(lastAttempt) >= minimumInterval
    }

    /// True when the newest Keychain item is old enough that its token is probably expired.
    /// Lets the provider run the CLI before the first secret read, so one fetch shows at most
    /// one Keychain prompt (the CLI rewrites the item, which would prompt again on a re-read).
    static func shouldPreRefresh(newestModification: Date?, now: Date) -> Bool {
        guard let newestModification else { return false }
        return now.timeIntervalSince(newestModification) >= likelyExpiredAge
    }
}
