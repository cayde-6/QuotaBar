import Foundation
import Testing

/// Pins how Claude Code's stored credentials are read. Claude Code owns this format, so
/// the cases that matter are the shapes it has actually been seen to write.
@Suite("Claude credentials")
struct ClaudeCredentialsTests {
    @Test("reads the access token and millisecond expiry")
    func standardShape() throws {
        let body = #"{"claudeAiOauth": {"accessToken": "tok", "refreshToken": "r", "expiresAt": 1797098400123, "scopes": ["user:inference", "user:profile"]}}"#
        let credentials = try ClaudeCredentialsStore.parseCredentials(Data(body.utf8)).get()

        #expect(credentials.accessToken == "tok")
        #expect(credentials.expiresAtMillis == 1_797_098_400_123)
    }

    @Test("an item holding only MCP server tokens asks for a sign-in instead of a format error")
    func mcpOnlyItem() {
        let body = #"{"mcpOAuth": {"some-server": {"accessToken": "x"}}}"#
        #expect(ClaudeCredentialsStore.parseCredentials(Data(body.utf8)) == .failure(.signInNeeded))
    }

    @Test("a string or missing expiry still yields the token")
    func looseExpiry() throws {
        let asString = #"{"claudeAiOauth": {"accessToken": "tok", "expiresAt": "1797098400123"}}"#
        #expect(try ClaudeCredentialsStore.parseCredentials(Data(asString.utf8)).get().expiresAtMillis == 1_797_098_400_123)

        let missing = #"{"claudeAiOauth": {"accessToken": "tok"}}"#
        #expect(try ClaudeCredentialsStore.parseCredentials(Data(missing.utf8)).get().expiresAtMillis == nil)
    }

    @Test("bytes that aren't a JSON object are malformed")
    func garbage() {
        #expect(ClaudeCredentialsStore.parseCredentials(Data("not json".utf8)) == .failure(.malformedResponse))
    }
}
