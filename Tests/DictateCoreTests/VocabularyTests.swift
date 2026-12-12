import DictateCore
import Foundation
import Testing

@Suite struct VocabularyTests {
    @Test func aliasReplacedWholeWordAnyCase() {
        #expect(Vocabulary.applyAliases("ask cashway now", [DictEntry(term: "Kejue", aliases: ["Cashway"])]) == "ask Kejue now")
    }

    @Test func aliasNotReplacedInsideWord() {
        #expect(Vocabulary.applyAliases("cashways", [DictEntry(term: "Kejue", aliases: ["Cashway"])]) == "cashways")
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

    @Test func exactSnippetIgnoresPunctuationAndCase() {
        #expect(Vocabulary.exactSnippet("My email.", [Snippet(trigger: "my email", text: "a@b.c")]) == "a@b.c")
    }

    @Test func expandSnippetInsideSentence() {
        #expect(Vocabulary.expandSnippets("send it to my email please", [Snippet(trigger: "my email", text: "a@b.c")])
            == "send it to a@b.c please")
    }

    @Test func entryJSONShapeUnchanged() throws {
        let data = try JSONEncoder().encode(DictEntry(term: "Kejue", aliases: ["Cashway"]))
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
}
