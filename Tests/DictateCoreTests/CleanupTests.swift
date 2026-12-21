import Foundation
import DictateCore
import Testing

@Suite struct CleanupTests {
    /// True when `needle` appears in `args` as consecutive elements.
    private func has(_ args: [String], _ needle: [String]) -> Bool {
        guard needle.count <= args.count else { return false }
        return (0...(args.count - needle.count)).contains { Array(args[$0..<$0 + needle.count]) == needle }
    }

    @Test func shortCleanSkipped() {
        #expect(CleanupPolicy.shouldSkip("send it now"))
    }

    @Test func fillerNotSkipped() {
        #expect(!CleanupPolicy.shouldSkip("um send it"))
        #expect(!CleanupPolicy.shouldSkip("Send it, no wait, delete it."))
        #expect(!CleanupPolicy.shouldSkip("you know it works"))
    }

    @Test func sevenWordsNotSkipped() {
        #expect(CleanupPolicy.shouldSkip("one two three four five six"))
        #expect(!CleanupPolicy.shouldSkip("one two three four five six seven"))
    }

    @Test func quickFormatCapitalisesAndAddsFullStop() {
        #expect(CleanupPolicy.quickFormat("send it now") == "Send it now.")
        #expect(CleanupPolicy.quickFormat("iPhone is ready") == "iPhone is ready.")
    }

    @Test func otherStylesAreNeverSkipped() {
        #expect(CleanupPolicy.shouldSkip("git status"))
        #expect(!CleanupPolicy.shouldSkip("git status", style: .code))
        #expect(!CleanupPolicy.shouldSkip("hey there", style: .casual))
    }

    @Test(arguments: [("Hi Karim,", "Hi Karim,"), ("wait…", "Wait…"), ("Note:", "Note:"), ("thanks 🙏", "Thanks 🙏"), ("one; two;", "One; two;"), ("room 5", "Room 5.")])
    func quickFormatAddsNoStopAfterPunctuationOrEmoji(raw: String, expected: String) {
        #expect(CleanupPolicy.quickFormat(raw) == expected)
    }

    @Test func quickFormatKeepsEndingPunctuation() {
        #expect(CleanupPolicy.quickFormat("is it done?") == "is it done?")
        #expect(CleanupPolicy.quickFormat("Done!") == "Done!")
    }

    @Test func claudeArgsContainModelEffortAndIsolationFlags() {
        let a = CLIInvocation.claude(model: "claude-haiku-5-5", effort: .low, systemPromptFile: "/p/prompt.txt")
        #expect(has(a, ["--model", "claude-haiku-5-5"]))
        #expect(has(a, ["--effort", "low"]))
        #expect(has(a, ["--system-prompt-file", "/p/prompt.txt"]))
        #expect(!a.contains("--system-prompt")) // the prompt itself never goes in the arguments
        #expect(a.contains("--strict-mcp-config"))
        #expect(a.contains("--no-session-persistence"))
        #expect(has(a, ["--tools", ""]))
        #expect(has(a, ["--setting-sources", ""]))
        #expect(has(a, ["--input-format", "stream-json"]))
    }

    @Test func codexArgsReadStdinWithModelEffortAndIsolation() {
        let a = CLIInvocation.codex(model: "gpt-6-luna", effort: .medium)
        #expect(a.first == "exec")
        #expect(a.last == "-") // the prompt comes from stdin
        #expect(has(a, ["-m", "gpt-6-luna"]))
        #expect(has(a, ["-c", "model_reasoning_effort=medium"]))
        #expect(has(a, ["--sandbox", "read-only"]))
        for f in CLIInvocation.codexDisabledFeatures { #expect(has(a, ["--disable", f])) }
        #expect(CLIInvocation.codexDisabledFeatures.contains("shell_tool"))
        for flag in ["--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules"] {
            #expect(a.contains(flag))
        }
    }

    @Test func emptyModelLeavesTheCLIDefault() {
        #expect(!CLIInvocation.codex(model: "", effort: .low).contains("-m"))
        #expect(!CLIInvocation.claude(model: "", effort: .low, systemPromptFile: "/p").contains("--model"))
        #expect(ModelCatalog.resolve(.claude, "") == "claude-haiku-5-5")
        #expect(ModelCatalog.resolve(.codex, "") == "gpt-6-luna")
        #expect(CLIInvocation.codex(model: "gpt-6-luna", effort: .low).contains("-m"))
        #expect(!CLIInvocation.codex(model: ModelCatalog.codexOwnChoice, effort: .low).contains("-m")) // Codex's own default
        #expect(ModelCatalog.resolve(.claude, "claude-sonnet-5-5") == "claude-sonnet-5-5")
    }

    @Test func locatorFindsFirstExisting() {
        let found = CLILocator.find("claude", home: "/Users/x", extraPATH: "/elsewhere/bin") { $0 == "/opt/homebrew/bin/claude" }
        #expect(found == "/opt/homebrew/bin/claude")
        let both: Set = ["/Users/x/.local/bin/claude", "/opt/homebrew/bin/claude"]
        #expect(CLILocator.find("claude", home: "/Users/x", extraPATH: "") { both.contains($0) } == "/Users/x/.local/bin/claude")
    }

    @Test func locatorSearchesLoginShellPATH() {
        let found = CLILocator.find("codex", home: "/Users/x", extraPATH: "/usr/bin::/Users/x/.nvm/v22/bin") { $0 == "/Users/x/.nvm/v22/bin/codex" }
        #expect(found == "/Users/x/.nvm/v22/bin/codex")
    }

    @Test func locatorNilWhenAbsent() {
        #expect(CLILocator.find("claude", home: "/Users/x", extraPATH: "/usr/bin") { _ in false } == nil)
    }

    @Test func userMessageIncludesStyleOnlyWhenNotStandard() {
        let standard = userMessage(CleanupInput(transcript: "hello there", style: .standard, context: nil))
        #expect(standard == "<transcript>\nhello there\n</transcript>")
        let casual = userMessage(CleanupInput(transcript: "hello there", style: .casual, context: nil))
        #expect(casual.hasPrefix("<transcript>\nhello there\n</transcript>"))
        #expect(casual.contains("<style>"))
    }

    @Test func userMessageCapsContext() {
        let nearby = String(repeating: "§", count: 5000)
        let ctx = ContextSnapshot(appName: "Slack", selected: "Zorvix", nearby: nearby)
        let m = userMessage(CleanupInput(transcript: "hi", style: .standard, context: ctx))
        #expect(m.contains("<app>Slack</app>"))
        #expect(m.contains("<selected_text>\nZorvix\n</selected_text>"))
        #expect(m.contains("<nearby_text>"))
        #expect(m.filter { $0 == "§" }.count == contextCap)
    }

    @Test func catalogHasExactlyOneRecommendedPerProvider() {
        for p in [Provider.claude, .codex] {
            #expect(ModelCatalog.models(p).filter(\.recommended).count == 1)
        }
        #expect(ModelCatalog.models(.claude).first(where: \.recommended)?.id == "claude-haiku-5-5")
    }

    @Test func settingsDefaultsComeFromCatalog() {
        #expect(Settings.defaults.claudeModel == ModelCatalog.recommendedModel(.claude))
        #expect(Settings.defaults.codexModel == "gpt-6-luna")
        #expect(Settings.defaults.claudeEffort == ModelCatalog.recommendedEffort(.claude))
        #expect(Settings.defaults.codexEffort == ModelCatalog.recommendedEffort(.codex))
    }

    // MARK: Codex app-server

    private func object(_ d: Data) -> [String: Any] {
        #expect(d.last == 10)
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    @Test func codexRPCBuildersMakeOneJSONLine() {
        #expect(CodexRPC.launchArguments.first == "app-server")
        for f in CLIInvocation.codexDisabledFeatures { #expect(has(CodexRPC.launchArguments, ["--disable", f])) }
        let i = object(CodexRPC.initialize(id: 1, version: "0.9.1"))
        #expect(i["method"] as? String == "initialize" && i["id"] as? Int == 1)
        #expect(((i["params"] as? [String: Any])?["clientInfo"] as? [String: String])?["name"] == "dictate")
        let n = object(CodexRPC.initialized)
        #expect(n["method"] as? String == "initialized" && n["id"] == nil)
        #expect(object(CodexRPC.rateLimitsRead(id: 2))["method"] as? String == "account/rateLimits/read")
        let t = object(CodexRPC.turnStart(id: 4, threadID: "T1", message: "hi\n\"x\"", effort: .high))["params"] as? [String: Any]
        #expect(t?["threadId"] as? String == "T1" && t?["effort"] as? String == "high")
        #expect((t?["input"] as? [[String: String]])?.first == ["type": "text", "text": "hi\n\"x\""])
        let x = object(CodexRPC.interrupt(id: 5, threadID: "T1", turnID: "U1"))["params"] as? [String: String]
        #expect(x == ["threadId": "T1", "turnId": "U1"])
        #expect((object(CodexRPC.unsubscribe(id: 6, threadID: "T1"))["params"] as? [String: String]) == ["threadId": "T1"])
    }

    @Test func codexThreadStartOmitsTheModelForEmptyAndOwnChoice() {
        let p = object(CodexRPC.threadStart(id: 2, model: "gpt-6-luna", systemPrompt: "P", cwd: "/c"))["params"] as? [String: Any]
        #expect(p?["model"] as? String == "gpt-6-luna")
        #expect(p?["baseInstructions"] as? String == "P" && p?["cwd"] as? String == "/c")
        #expect(p?["sandbox"] as? String == "read-only" && p?["approvalPolicy"] as? String == "never")
        #expect(p?["ephemeral"] as? Bool == true)
        for m in ["", ModelCatalog.codexOwnChoice] {
            let q = object(CodexRPC.threadStart(id: 2, model: m, systemPrompt: "P", cwd: "/c"))["params"] as? [String: Any]
            #expect(q?["model"] == nil)
        }
    }

    @Test func codexNotSupportedRepliesWithTheSameId() {
        let n = object(CodexRPC.notSupported(idJSON: Data("7".utf8)))
        #expect(n["id"] as? Int == 7 && (n["error"] as? [String: Any])?["code"] as? Int == -32601)
        let s = object(CodexRPC.notSupported(idJSON: Data(#""abc""#.utf8)))
        #expect(s["id"] as? String == "abc")
    }

    @Test func codexParseReadsResponses() {
        #expect(CodexRPC.parse(Data(#"{"id":2,"result":{"thread":{"id":"T1"},"model":"gpt-6-luna"}}"#.utf8))
                == .response(id: 2, threadID: "T1", turnID: nil, failed: false))
        #expect(CodexRPC.parse(Data(#"{"id":3,"result":{"turn":{"id":"U1","status":"inProgress"}}}"#.utf8))
                == .response(id: 3, threadID: nil, turnID: "U1", failed: false))
        #expect(CodexRPC.parse(Data(#"{"id":3,"error":{"code":-32600,"message":"x"}}"#.utf8))
                == .response(id: 3, threadID: nil, turnID: nil, failed: true))
    }

    @Test func codexParseReadsNotifications() {
        let err = #"{"method":"error","params":{"error":{"message":"The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.","codexErrorInfo":"modelNotFound","additionalDetails":null},"willRetry":false,"threadId":"T1","turnId":"U1"}}"#
        #expect(CodexRPC.parse(Data(err.utf8)) == .error(threadID: "T1", code: "modelNotFound"))
        let objectCode = #"{"method":"error","params":{"error":{"message":"m","codexErrorInfo":{"httpConnectionFailed":{}}},"threadId":"T1"}}"#
        #expect(CodexRPC.parse(Data(objectCode.utf8)) == .error(threadID: "T1", code: nil))
        let failed = #"{"method":"turn/completed","params":{"threadId":"T1","turn":{"id":"U1","status":"failed","error":{"message":"x","codexErrorInfo":"modelNotFound"}}}}"#
        #expect(CodexRPC.parse(Data(failed.utf8)) == .turnEnded(threadID: "T1", status: .failed, errorCode: "modelNotFound"))
        let done = #"{"method":"turn/completed","params":{"threadId":"T1","turn":{"id":"U1","status":"completed"}}}"#
        #expect(CodexRPC.parse(Data(done.utf8)) == .turnEnded(threadID: "T1", status: .completed, errorCode: nil))
        let stopped = #"{"method":"turn/completed","params":{"threadId":"T1","turn":{"id":"U1","status":"interrupted"}}}"#
        #expect(CodexRPC.parse(Data(stopped.utf8)) == .turnEnded(threadID: "T1", status: .interrupted, errorCode: nil))
        let msg = #"{"method":"item/completed","params":{"threadId":"T1","turnId":"U1","item":{"type":"agentMessage","id":"i","text":"Hello."}}}"#
        #expect(CodexRPC.parse(Data(msg.utf8)) == .agentMessage(threadID: "T1", text: "Hello."))
        let other = #"{"method":"item/completed","params":{"threadId":"T1","item":{"type":"reasoning","id":"i"}}}"#
        #expect(CodexRPC.parse(Data(other.utf8)) == .other)
        #expect(CodexRPC.parse(Data(#"{"method":"thread/tokenUsage/updated","params":{"threadId":"T1"}}"#.utf8)) == .other)
        #expect(CodexRPC.parse(Data("not json".utf8)) == .other)
    }

    @Test func codexParseSeesServerRequests() {
        #expect(CodexRPC.parse(Data(#"{"id":9,"method":"item/commandExecution/requestApproval","params":{}}"#.utf8))
                == .serverRequest(idJSON: Data("9".utf8)))
        #expect(CodexRPC.parse(Data(#"{"id":"a-1","method":"x","params":{}}"#.utf8)) == .serverRequest(idJSON: Data(#""a-1""#.utf8)))
    }

    @Test func codexFailureKindsAreFixedTags() {
        #expect(CodexRPC.failureKind(errorCode: "modelNotFound") == "model not supported")
        #expect(CodexRPC.failureKind(errorCode: "unauthorized") == "status 401")
        #expect(CodexRPC.failureKind(errorCode: "usageLimitExceeded") == "usage limit")
        #expect(CodexRPC.failureKind(errorCode: "rateLimitExceeded") == "usage limit")
        #expect(CodexRPC.failureKind(errorCode: "other") == nil)
        #expect(CodexRPC.failureKind(errorCode: nil) == nil)
    }
}
