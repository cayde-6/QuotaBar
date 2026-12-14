import Foundation
import Testing

@Suite("Claude usage rate-limit backoff")
struct ClaudeRateLimitTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("missing and zero Retry-After values pause automatic requests")
    func minimumPause() {
        #expect(ClaudeRetryPolicy.delay(retryAfter: nil, now: now) == 900)
        #expect(ClaudeRetryPolicy.delay(retryAfter: "0", now: now) == 900)
        #expect(ClaudeRetryPolicy.delay(retryAfter: "invalid", now: now) == 900)
    }

    @Test("a longer Retry-After delay is respected")
    func secondsDelay() {
        #expect(ClaudeRetryPolicy.delay(retryAfter: "1800", now: now) == 1800)
    }

    @Test("an HTTP-date Retry-After delay is respected")
    func dateDelay() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let retryAfter = formatter.string(from: now.addingTimeInterval(3600))

        #expect(ClaudeRetryPolicy.delay(retryAfter: retryAfter, now: now) == 3600)
    }
}

@Suite("Claude CLI token refresh throttling")
struct ClaudeCLIRefreshPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("the first attempt is always allowed")
    func firstAttempt() {
        #expect(ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: nil, now: now))
    }

    @Test("attempts wait 60 seconds")
    func throttled() {
        #expect(!ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: now.addingTimeInterval(-59), now: now))
        #expect(ClaudeCLIRefreshPolicy.shouldAttempt(lastAttempt: now.addingTimeInterval(-60), now: now))
    }

    @Test("pre-refresh only for an item older than 7 hours")
    func preRefresh() {
        #expect(!ClaudeCLIRefreshPolicy.shouldPreRefresh(newestModification: nil, now: now))
        #expect(!ClaudeCLIRefreshPolicy.shouldPreRefresh(newestModification: now.addingTimeInterval(-7 * 3600 + 1), now: now))
        #expect(ClaudeCLIRefreshPolicy.shouldPreRefresh(newestModification: now.addingTimeInterval(-7 * 3600), now: now))
        #expect(ClaudeCLIRefreshPolicy.shouldPreRefresh(newestModification: now.addingTimeInterval(-24 * 3600), now: now))
    }
}

@Suite("Refresh triggers")
struct RefreshTriggerTests {
    @Test("only the Refresh button and re-enabling may run the CLI; launch may prompt but not run it")
    func permissions() {
        #expect(!RefreshTrigger.background.allowInteraction)
        #expect(!RefreshTrigger.background.allowCLIRefresh)
        #expect(RefreshTrigger.launch.allowInteraction)
        #expect(!RefreshTrigger.launch.allowCLIRefresh)
        #expect(RefreshTrigger.userAction.allowInteraction)
        #expect(RefreshTrigger.userAction.allowCLIRefresh)
    }
}
