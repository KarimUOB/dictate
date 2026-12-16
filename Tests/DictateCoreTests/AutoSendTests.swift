import DictateCore
import Testing

@Suite struct AutoSendTests {
    private let chat = AppRule(bundleID: "com.example.chat", name: "Chat App", autoSend: true, style: .standard)
    private let brave = "com.brave.Browser"

    @Test func appRuleMatches() {
        #expect(AutoSend.shouldSend(bundleID: chat.bundleID, tabURL: nil, rules: [chat], urls: []))
    }

    @Test func appRuleWithAutoSendOffDoesNot() {
        var rule = chat
        rule.autoSend = false
        #expect(!AutoSend.shouldSend(bundleID: chat.bundleID, tabURL: nil, rules: [rule], urls: []))
    }

    @Test func urlMatchesHostAndPort() {
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://localhost:8080/x", rules: [], urls: ["localhost:8080"]))
    }

    @Test func urlWrongPortDoesNot() {
        #expect(!AutoSend.shouldSend(bundleID: brave, tabURL: "http://localhost:3000/x", rules: [], urls: ["localhost:8080"]))
    }

    @Test func loopbackAliases() {
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://127.0.0.1:8080/", rules: [], urls: ["localhost:8080"]))
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://[::1]:8080/", rules: [], urls: ["localhost:8080"]))
        #expect(AutoSend.shouldSend(bundleID: brave, tabURL: "http://localhost:8080/", rules: [], urls: ["127.0.0.1:8080"]))
    }

    @Test func nilURLDoesNot() {
        #expect(!AutoSend.shouldSend(bundleID: brave, tabURL: nil, rules: [chat], urls: ["localhost:8080"]))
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
