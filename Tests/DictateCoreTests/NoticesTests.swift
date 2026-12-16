import Testing
@testable import DictateCore

@Suite struct NoticesTests {
    @Test func statusCodes() {
        #expect(AIReason.http(401) == .keyRejected)
        #expect(AIReason.http(403) == .keyRejected)
        #expect(AIReason.http(402) == .outOfCredit)
        #expect(AIReason.http(429) == .outOfCredit)
        #expect(AIReason.http(404) == .modelNotFound)
        #expect(AIReason.http(500) == .serverError(500))
    }

    @Test func cliAuthError() {
        #expect(AIReason.cli("error_during_execution status 401", tool: "Codex") == .notSignedIn(tool: "Codex"))
        #expect(AIReason.cli("status 500", tool: "Codex") == nil)
        #expect(AIReason.cli(nil, tool: "Codex") == nil)
    }

    @Test func testButtonWordsStayAsTheyWere() {
        #expect(AIReason.keyRejected.testWords == "Key rejected")
        #expect(AIReason.unreachable(local: true).testWords == "Can't reach the server. Is it running?")
        #expect(AIReason.unreachable(local: false).testWords == "Can't reach the server")
        #expect(AIReason.notInstalled(tool: "Claude Code").testWords == "Claude Code isn't installed")
        #expect(AIReason.notSignedIn(tool: "Codex").testWords == "Not signed in to Codex")
    }

    @Test func notices() {
        #expect(AIReason.notice("Clean-up failed", .timedOut, tail: ": pasted as spoken") == "Clean-up failed (timed out): pasted as spoken")
        #expect(AIReason.notice("Clean-up failed", nil, tail: ": pasted as spoken") == "Clean-up failed: pasted as spoken")
        #expect(AIReason.notice("Couldn't edit that", .outOfCredit) == "Couldn't edit that (out of credit or rate limited)")
    }

    @Test func globeKey() {
        #expect(!GlobeKey.conflicts(usageType: 0, usesFn: true))
        #expect(GlobeKey.conflicts(usageType: 2, usesFn: true))
        #expect(GlobeKey.conflicts(usageType: nil, usesFn: true))
        #expect(!GlobeKey.conflicts(usageType: 2, usesFn: false))
    }
}
