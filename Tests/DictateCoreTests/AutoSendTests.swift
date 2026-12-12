import DictateCore
import Testing

@Suite struct AutoSendTests {
    private let t3 = AppRule(bundleID: "com.t3tools.t3code", name: "T3 Code", autoSend: true, style: .standard)
    private let brave = "com.brave.Browser"

    @Test func appRuleMatches() {
        #expect(AutoSend.shouldSend(bundleID: t3.bundleID, tabURL: nil, rules: [t3], urls: []))
    }

    @Test func appRuleWithAutoSendOffDoesNot() {
        var rule = t3
        rule.autoSend = false
        #expect(!AutoSend.shouldSend(bundleID: t3.bundleID, tabURL: nil, rules: [rule], urls: []))
    }

    @Test func urlMatchesHostAndPort() {
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://localhost:3773/x", rules: [], urls: ["localhost:3773"]))
    }

    @Test func urlWrongPortDoesNot() {
        #expect(!AutoSend.shouldSend(bundleID: brave, tabURL: "http://localhost:3000/x", rules: [], urls: ["localhost:3773"]))
    }

    @Test func loopbackAliases() {
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://127.0.0.1:3773/", rules: [], urls: ["localhost:3773"]))
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://[::1]:3773/", rules: [], urls: ["localhost:3773"]))
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://localhost:3773/", rules: [], urls: ["127.0.0.1:3773"]))
    }

    @Test func nilURLDoesNot() {
        #expect(!AutoSend.shouldSend(bundleID: brave, tabURL: nil, rules: [t3], urls: ["localhost:3773"]))
    }

    @Test func addressWithoutPortMatchesAnyPortOnThatHost() {
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "https://chatgpt.com/c/1", rules: [], urls: ["chatgpt.com"]))
        #expect(!AutoSend.shouldSend(bundleID: brave, tabURL: "https://example.com/", rules: [], urls: ["chatgpt.com"]))
    }

    @Test func browsersNeedTabURL() {
        for id in ["com.brave.Browser", "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser"] {
            #expect(AutoSend.needsTabURL(bundleID: id))
        }
        #expect(!AutoSend.needsTabURL(bundleID: "com.apple.Notes"))
    }
}
