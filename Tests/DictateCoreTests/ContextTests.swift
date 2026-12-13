import DictateCore
import Foundation
import Testing

@Suite struct ContextTests {
    @Test func secureFieldYieldsNoText() {
        let c = ContextSanitizer.make(appName: "Safari", role: "AXTextField", subrole: "AXSecureTextField",
                                      value: "hunter2", selectedRange: NSRange(location: 0, length: 7), selected: "hunter2")
        #expect(c == ContextSnapshot(appName: "Safari"))
    }

    @Test func unknownRoleYieldsNoText() {
        // The role couldn't be read (a timeout or an error): it might be a password field.
        let c = ContextSanitizer.make(appName: "Safari", role: nil, subrole: nil,
                                      value: "hunter2", selectedRange: NSRange(location: 0, length: 7), selected: "hunter2")
        #expect(c == ContextSnapshot(appName: "Safari"))
        #expect(ContextSanitizer.make(appName: "", role: nil, subrole: nil, value: "hunter2",
                                      selectedRange: nil, selected: "hunter2") == nil)
    }

    @Test func textIsReadOnlyWhenTheRoleIsKnownAndNotSecure() {
        #expect(ContextSanitizer.mayRead(role: "AXTextArea", subrole: nil))
        #expect(!ContextSanitizer.mayRead(role: nil, subrole: nil))
        #expect(!ContextSanitizer.mayRead(role: nil, subrole: "AXSearchField"))
        #expect(!ContextSanitizer.mayRead(role: "AXTextField", subrole: "AXSecureTextField"))
        #expect(!ContextSanitizer.mayRead(role: "AXSecureTextField", subrole: nil))
    }

    @Test func capsAroundCursor() throws {
        let value = String(repeating: "a", count: 5000) + "X" + String(repeating: "b", count: 4999) // "X" at 5,000
        let c = ContextSanitizer.make(appName: "Notes", role: "AXTextArea", subrole: nil, value: value,
                                      selectedRange: NSRange(location: 5000, length: 0), selected: nil)
        let nearby = try #require(c?.nearby)
        #expect(nearby.count <= contextCap)
        #expect(nearby.contains("X"))
        #expect(nearby.hasPrefix("a") && nearby.hasSuffix("b")) // centred: text on both sides of the cursor
    }

    @Test func capsSelection() {
        let c = ContextSanitizer.make(appName: "Notes", role: "AXTextArea", subrole: nil, value: nil,
                                      selectedRange: nil, selected: String(repeating: "s", count: 5000))
        #expect(c?.selected?.count == contextCap)
    }

    @Test func cursorNearTheEndStillGivesAFullWindow() {
        let value = String(repeating: "a", count: 9999) + "Z"
        let c = ContextSanitizer.make(appName: "Notes", role: "AXTextArea", subrole: nil, value: value,
                                      selectedRange: NSRange(location: 9999, length: 0), selected: nil)
        #expect(c?.nearby?.count == contextCap)
        #expect(c?.nearby?.hasSuffix("Z") == true)
    }

    @Test func noRangeTakesTheEnd() {
        let value = String(repeating: "a", count: 5000) + "END"
        let c = ContextSanitizer.make(appName: "Notes", role: "AXTextArea", subrole: nil, value: value,
                                      selectedRange: NSRange(location: NSNotFound, length: 0), selected: nil)
        #expect(c?.nearby?.hasSuffix("END") == true)
    }

    @Test func windowNeverSplitsACharacter() throws {
        // Each 👍🏽 is 4 UTF-16 units; an odd offset puts both window edges inside one.
        let value = String(repeating: "👍🏽", count: 2000)
        let c = ContextSanitizer.make(appName: "Slack", role: "AXTextArea", subrole: nil, value: value,
                                      selectedRange: NSRange(location: 4001, length: 0), selected: nil)
        let nearby = try #require(c?.nearby)
        #expect(nearby.allSatisfy { $0 == "👍🏽" })
        #expect(nearby.utf16.count <= contextCap)
    }

    @Test func nilValueGivesAppOnly() {
        let c = ContextSanitizer.make(appName: "Notes", role: "AXTextArea", subrole: nil, value: nil,
                                      selectedRange: nil, selected: nil)
        #expect(c == ContextSnapshot(appName: "Notes"))
    }

    @Test func editMessageTagsBoth() {
        let m = editMessage(selected: "Hello there, friend.", instruction: "make it formal")
        #expect(m.contains("<selected_text>\nHello there, friend.\n</selected_text>"))
        #expect(m.contains("<instruction>\nmake it formal\n</instruction>"))
    }

    @Test func editKeepsTheSelectionsEdges() {
        // A triple-clicked paragraph ends in a line break; the CLI's answer comes back trimmed.
        #expect(withEdges(of: "Hello there, friend.\n", "Hi.") == "Hi.\n")
        #expect(withEdges(of: "  indented", "done") == "  done")
        #expect(withEdges(of: "plain", "done") == "done")
    }

    @Test func translatePromptNamesLanguage() {
        #expect(Prompts.translate("Arabic").contains("Arabic"))
        #expect(Prompts.translate("French").contains("French"))
        #expect(!Prompts.translate("French").contains("Arabic"))
    }
}

@Suite struct ScriptHookTests {
    private let out = { (s: String) in Data(s.utf8) }

    @Test func exitZeroWithOutputReplacesTheText() {
        #expect(ScriptHook.result(original: "hi", exitCode: 0, stdout: out("HI\n")) == "HI") // trailing line break dropped
    }

    @Test func failureKeepsTheText() {
        #expect(ScriptHook.result(original: "hi", exitCode: 1, stdout: out("HI")) == "hi")
        #expect(ScriptHook.result(original: "hi", exitCode: nil, stdout: out("HI")) == "hi") // killed or timed out
    }

    @Test func emptyOutputKeepsTheText() {
        #expect(ScriptHook.result(original: "hi", exitCode: 0, stdout: Data()) == "hi")
        #expect(ScriptHook.result(original: "hi", exitCode: 0, stdout: out(" \n\n")) == "hi")
    }

    @Test func innerLineBreaksStay() {
        #expect(ScriptHook.result(original: "x", exitCode: 0, stdout: out("a\nb\n")) == "a\nb")
    }
}
