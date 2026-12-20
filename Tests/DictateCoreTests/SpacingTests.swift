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
}
