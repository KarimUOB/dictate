import DictateCore
import Foundation
import Testing

@Suite struct VocabularyTests {
    @Test func aliasReplacedWholeWordAnyCase() {
        #expect(Vocabulary.applyAliases("ask zorvick now", [DictEntry(term: "Zorvix", aliases: ["Zorvick"])]) == "ask Zorvix now")
    }

    @Test(arguments: [
        ("I met Karim Arafa", "I met Karim Arafa"),
        ("I met Karim", "I met Karim Arafa"),
        ("i met karim arafa", "i met Karim Arafa"),
    ])
    func anAliasThatIsAWordOfItsTermDoesNotDoubleIt(text: String, expected: String) {
        let entries = [DictEntry(term: "Karim Arafa", aliases: ["Karim"])]
        let once = Vocabulary.applyAliases(text, entries)
        #expect(once == expected)
        #expect(Vocabulary.applyAliases(once, entries) == once)
        #expect(Vocabulary.applyAliases("github copilot", [DictEntry(term: "GitHub Copilot", aliases: ["copilot"])]) == "GitHub Copilot")
    }

    @Test func aliasNotReplacedInsideWord() {
        #expect(Vocabulary.applyAliases("zorvicks", [DictEntry(term: "Zorvix", aliases: ["Zorvick"])]) == "zorvicks")
    }

    @Test func cleanedCapsAndDedupes() {
        let many = (0...100).map { DictEntry(term: "t\($0)", aliases: []) }
        #expect(many.count == 101)
        #expect(Vocabulary.cleaned(many).count == 100)

        let nine = DictEntry(term: "Term", aliases: (0..<9).map { "a\($0)" })
        #expect(Vocabulary.cleaned([nine]).first?.aliases.count == 8)

        let long = DictEntry(term: String(repeating: "x", count: 51), aliases: [])
        #expect(Vocabulary.cleaned([long]).isEmpty)
        let fifty = DictEntry(term: String(repeating: "x", count: 50), aliases: [])
        #expect(Vocabulary.cleaned([fifty]).count == 1)

        let dupes = Vocabulary.cleaned([DictEntry(term: "Foo", aliases: []), DictEntry(term: "foo", aliases: [])])
        #expect(dupes.map(\.term) == ["Foo"])

        #expect(Vocabulary.cleaned([DictEntry(term: "  New \n York ", aliases: [])]).first?.term == "New York")
    }

    @Test func boostTermsMirrorCleanedEntries() {
        let entries = [DictEntry(term: "  Zorvix ", aliases: ["Zorvick", " ", "zorvick"]),
                       DictEntry(term: "zorvix", aliases: ["Zor vicks"]),
                       DictEntry(term: "", aliases: ["orphan"]),
                       DictEntry(term: "Xcode", aliases: [])]
        let boost = Vocabulary.boostTerms(entries)
        #expect(boost.map(\.text) == ["Zorvix", "Xcode"])
        #expect(boost.map(\.aliases) == [["Zorvick"], []])
        let cleaned = Vocabulary.cleaned(entries)
        #expect(boost.map(\.text) == cleaned.map(\.term))
        #expect(boost.map(\.aliases) == cleaned.map(\.aliases))
        #expect(Vocabulary.boostTerms([]).isEmpty)
    }

    @Test func exactSnippetIgnoresPunctuationAndCase() {
        #expect(Vocabulary.exactSnippet("My email.", [Snippet(trigger: "my email", text: "a@b.c")]) == "a@b.c")
    }

    @Test func expandSnippetInsideSentence() {
        #expect(Vocabulary.expandSnippets("send it to my email please", [Snippet(trigger: "my email", text: "a@b.c")])
            == "send it to a@b.c please")
    }

    @Test(arguments: ["Sure, what's my address, you ask.", "Sure, what\u{2019}s my address, you ask.", "Sure, whats my address, you ask."])
    func aTriggerWithAnApostropheExpandsInsideASentence(text: String) {
        #expect(Vocabulary.expandSnippets(text, [Snippet(trigger: "what's my address", text: "1 Main St")]) == "Sure, 1 Main St, you ask.")
        #expect(Vocabulary.exactSnippet("What\u{2019}s my address?", [Snippet(trigger: "what's my address", text: "x")]) == "x")
    }

    @Test func insertedTextIsNotScannedForOtherTriggers() {
        let snippets = [Snippet(trigger: "my email", text: "a@b.c"), Snippet(trigger: "sign off", text: "Regards, send to my email")]
        #expect(Vocabulary.expandSnippets("Okay. Sign off.", snippets) == "Okay. Regards, send to my email.")
        #expect(Vocabulary.expandSnippets("sign off and my email", snippets) == "Regards, send to my email and a@b.c")
    }

    @Test func anArabicTriggerWithoutHamzaMatchesTheTranscriptWithIt() {
        let sn = [Snippet(trigger: "ايميلي", text: "a@b.c"), Snippet(trigger: "أهلا", text: "hello")]
        #expect(Vocabulary.expandSnippets("ارسل إيميلِي الآن", sn) == "ارسل a@b.c الآن")
        #expect(Vocabulary.expandSnippets("قال اهلا", sn) == "قال hello")
        #expect(Vocabulary.exactSnippet("إِيميلي", sn) == "a@b.c")
    }

    @Test func entryJSONShapeUnchanged() throws {
        let data = try JSONEncoder().encode(DictEntry(term: "Zorvix", aliases: ["Zorvick"]))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(obj.keys) == ["term", "aliases"])
        let back = try JSONDecoder().decode([DictEntry].self, from: Data(#"[{"term":"X"}]"#.utf8))
        #expect(back.first?.aliases == [])
    }

    @Test func snippetJSONShapeUnchanged() throws {
        let data = try JSONEncoder().encode(Snippet(trigger: "my email", text: "a@b.c"))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(obj.keys) == ["trigger", "text"])
    }

    private func fill(_ text: String, clipboard: @autoclosure () -> String = "CLIP") -> String {
        Vocabulary.fillVariables(text, date: "D", time: "T", clipboard: clipboard)
    }

    @Test func variablesAreFilled() {
        #expect(fill("{date}") == "D")
        #expect(fill("at {time}") == "at T")
        #expect(fill("{clipboard}!") == "CLIP!")
        #expect(fill("{date} {time} {date}") == "D T D")
    }

    @Test func variablesAnyCaseAndUnknownLeftAlone() {
        #expect(fill("{Date} {TIME} {ClipBoard}") == "D T CLIP")
        #expect(fill("Hi {name}, {date}") == "Hi {name}, D")
        #expect(fill("{ date } {} {dat}") == "{ date } {} {dat}")
    }

    @Test func clipboardIsReadOnlyWhenUsedAndNeverFilledAgain() {
        var reads = 0
        #expect(Vocabulary.fillVariables("{date} {time}", date: "D", time: "T") { reads += 1; return "x" } == "D T")
        #expect(reads == 0)
        #expect(Vocabulary.fillVariables("{clipboard}{clipboard}", date: "D", time: "T") { reads += 1; return "{date}" } == "{date}{date}")
        #expect(reads == 1)
    }
}
