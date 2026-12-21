import Testing
@testable import DictateCore

@Suite struct SpacingTests {
    @Test(arguments: [
        (Character("."), "Another", true),
        (Character("e"), "and", true),
        (Character("7"), "items", true),
        (Character(")"), "and", true),
        (Character("%"), "more", true),
        (Character("d"), "(see", true),
        (Character("e"), "\u{201C}Hi", true),
        (Character("\u{060C}"), "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}", true),
        (Character("s"), "$50 a month.", true),
        (Character("s"), "\u{20AC}50", true),
        (Character("s"), "\u{00A3}50", true),
        (Character("e"), "@karim", true),
        (Character("e"), "#42", true),
        (Character(" "), "Another", false),
        (Character("\n"), "Another", false),
        (Character("("), "see", false),
        (Character("\""), "see", false),
        (Character("/"), "see", false),
        (Character("@"), "see", false),
        (Character("-"), "see", false),
        (Character("\u{1F600}"), "see", false),
        (Character("e"), "\nNew", false),
        (Character("e"), ", then", false),
        (Character("e"), "", false),
    ])
    func table(before: Character, text: String, expected: Bool) {
        #expect(Spacing.needsLeadingSpace(after: before, text: text) == expected)
    }

    @Test func unknownCharacterAddsNothing() {
        #expect(!Spacing.needsLeadingSpace(after: nil, text: "Another"))
    }

    private func lowers(_ before: Character?, _ text: String, name: Bool = false) -> Bool {
        Spacing.lowercasesFirst(after: before, text: text, isName: { _ in name })
    }

    @Test(arguments: ["English", "French", "Arabic", "Spanish", "German", "Italian", "Chinese", "Japanese", "Indian", "American", "British",
                      "Emirati", "Egyptian", "European", "Muslim", "Christian", "Christmas", "Easter", "Ramadan", "Eid", "God"])
    func languagesNationalitiesAndHolidaysKeepTheirCapital(word: String) {
        #expect(!lowers("e", word + " is"))
    }

    @Test func continuingASentenceLowersTheFirstWord() {
        #expect(lowers("e", "And then"))
        #expect(lowers(",", "Then"))
        #expect(lowers(";", "Then"))
        #expect(lowers("7", "Then"))
        #expect(Spacing.joined("And then", after: "e", isName: { _ in false }) == " and then")
        #expect(Spacing.joined("Then", after: ",", isName: { _ in false }) == " then")
    }

    @Test(arguments: [".", "!", "?", ":", "\n", " "] as [Character])
    func aSentenceEndKeepsTheCapital(before: Character) {
        #expect(!lowers(before, "Then"))
    }

    @Test(arguments: ["I think", "I'm here", "I\u{2019}ll go", "I've", "I'd", "NASA is", "OK then", "McDonald is", "Monday is",
                      "December", "may", "7 things", "(see", "\u{201C}Hi", "and then", ""])
    func someWordsKeepTheirCapital(text: String) {
        #expect(!lowers("e", text))
        #expect(Spacing.joined(text, after: "e", isName: { _ in false }).trimmingPrefix(" ") == text[...])
    }

    @Test func aNameKeepsItsCapital() {
        #expect(!lowers("e", "Karim said", name: true))
        #expect(Spacing.joined("Karim said", after: "e", isName: { $0 == "Karim" }) == " Karim said")
    }

    @Test func unknownBeforeChangesNothing() {
        #expect(Spacing.joined("And then", after: nil, isName: { _ in false }) == "And then")
    }

    @Test func lookingBackPastSpaces() {
        func j(_ text: String, _ tail: String?) -> String { Spacing.joined(text, after: tail, isName: { _ in false }) }
        #expect(j("And then", "hello ") == "and then")
        #expect(j("And then", "hello") == " and then")
        #expect(j("And then", "Done. ") == "And then")
        #expect(j("And then", "hello\n") == "And then")
        #expect(j("And then", "hello\n  ") == "And then")
        #expect(j("And then", "        ") == "And then")
        #expect(j("And", "hello\t") == "and")
        #expect(j("And", "hello\u{00A0}") == "and")
        #expect(j("And", "") == "And")
        #expect(j("And", nil) == "And")
    }

    @Test func theNameCheckGetsTheFirstWord() {
        var asked: [String] = []
        _ = Spacing.lowercasesFirst(after: "e", text: "Dogs' bone", isName: { asked.append($0); return false })
        #expect(asked == ["Dogs"])
    }
}
