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

    @Test func quickFormatKeepsEndingPunctuation() {
        #expect(CleanupPolicy.quickFormat("is it done?") == "is it done?")
        #expect(CleanupPolicy.quickFormat("Done!") == "Done!")
    }

    @Test func claudeArgsContainModelEffortAndIsolationFlags() {
        let a = CLIInvocation.claude(model: "claude-haiku-5-5", effort: .low, systemPrompt: "P")
        #expect(has(a, ["--model", "claude-haiku-5-5"]))
        #expect(has(a, ["--effort", "low"]))
        #expect(has(a, ["--system-prompt", "P"]))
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
        #expect(has(a, ["--disable", "shell_tool"]))
        for flag in ["--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules"] {
            #expect(a.contains(flag))
        }
    }

    @Test func emptyModelLeavesTheCLIDefault() {
        #expect(!CLIInvocation.codex(model: "", effort: .low).contains("-m"))
        #expect(!CLIInvocation.claude(model: "", effort: .low, systemPrompt: "P").contains("--model"))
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
}
