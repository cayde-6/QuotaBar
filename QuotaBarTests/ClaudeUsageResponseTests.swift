import Foundation
import Testing

/// Pins the shape of Claude's `/api/oauth/usage` body that QuotaBar depends on. The
/// endpoint is not a published API, so these fixtures are the contract: if Anthropic
/// changes the shape, the failure should say "format changed", never show wrong numbers.
@Suite("Claude usage response")
struct ClaudeUsageResponseTests {
    /// Representative body, including the extra keys the endpoint returns alongside the
    /// two windows QuotaBar reads. Unknown keys must be ignored.
    private let fullBody = """
    {
      "five_hour": {"utilization": 37.0, "resets_at": "2026-12-12T18:00:00.123456+00:00"},
      "seven_day": {"utilization": 12.5, "resets_at": "2026-12-15T09:00:00+00:00"},
      "seven_day_oauth_apps": null,
      "seven_day_opus": {"utilization": 0.0, "resets_at": null},
      "extra_usage": {"is_enabled": false, "monthly_limit": null, "used_credits": null}
    }
    """

    @Test("reads both windows as remaining percentages and ignores unknown keys")
    func fullBodyParses() throws {
        let quota = try ClaudeUsageResponse.parseUsage(Data(fullBody.utf8))

        #expect(quota.shortWindow?.remainingPercentage == 63)
        #expect(quota.weeklyWindow?.remainingPercentage == 87.5)
        #expect(quota.planWindow == nil)
        let shortReset = try #require(quota.shortWindow?.resetsAt)
        #expect(abs(shortReset.timeIntervalSince1970 - 1_797_098_400.123) < 0.001)
        #expect(quota.weeklyWindow?.resetsAt == Date(timeIntervalSince1970: 1_797_325_200))
    }

    @Test("one window present is enough")
    func singleWindow() throws {
        let body = #"{"five_hour": null, "seven_day": {"utilization": 90, "resets_at": null}}"#
        let quota = try ClaudeUsageResponse.parseUsage(Data(body.utf8))

        #expect(quota.shortWindow == nil)
        #expect(quota.weeklyWindow?.remainingPercentage == 10)
        #expect(quota.weeklyWindow?.resetsAt == nil)
    }

    @Test("an unparseable reset date keeps the percentage")
    func badDateKeepsPercentage() throws {
        let body = #"{"five_hour": {"utilization": 50, "resets_at": "next tuesday"}}"#
        let quota = try ClaudeUsageResponse.parseUsage(Data(body.utf8))

        #expect(quota.shortWindow?.remainingPercentage == 50)
        #expect(quota.shortWindow?.resetsAt == nil)
    }

    @Test("valid JSON without the known windows reports a format change")
    func renamedFieldsAreUnsupported() {
        let renamed = #"{"session_window": {"utilization": 10}, "weekly_window": {"utilization": 20}}"#
        #expect(throws: QuotaError.unsupportedResponse) {
            try ClaudeUsageResponse.parseUsage(Data(renamed.utf8))
        }

        let retyped = #"{"five_hour": {"utilization": "10%"}, "seven_day": {"used": 20}}"#
        #expect(throws: QuotaError.unsupportedResponse) {
            try ClaudeUsageResponse.parseUsage(Data(retyped.utf8))
        }
    }

    @Test("a body that isn't a JSON object is malformed, not a format change")
    func garbageIsMalformed() {
        #expect(throws: QuotaError.malformedResponse) {
            try ClaudeUsageResponse.parseUsage(Data("<html>502 Bad Gateway</html>".utf8))
        }
        #expect(throws: QuotaError.malformedResponse) {
            try ClaudeUsageResponse.parseUsage(Data("[]".utf8))
        }
    }
}

extension ClaudeUsageResponseTests {
    @Test("seven_day_oauth_apps stands in when seven_day is absent")
    func oauthAppsWeeklyFallback() throws {
        let body = #"{"five_hour": null, "seven_day": null, "seven_day_oauth_apps": {"utilization": 40, "resets_at": null}}"#
        let quota = try ClaudeUsageResponse.parseUsage(Data(body.utf8))

        #expect(quota.shortWindow == nil)
        #expect(quota.weeklyWindow?.remainingPercentage == 60)
    }
}
