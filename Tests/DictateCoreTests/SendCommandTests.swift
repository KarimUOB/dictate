import Testing
@testable import DictateCore

@Suite struct SendCommandTests {
    @Test(arguments: [
        ("See you tomorrow. Send it.", "See you tomorrow."),
        ("Send it", ""),
        ("send it.", ""),
        ("Done! Press Enter", "Done!"),
        ("Is that ok? HIT ENTER!", "Is that ok?"),
        ("First line\nsend it", "First line"),
        ("First line.\n\nPress enter.  ", "First line."),
    ])
    func stripsASentenceOfItsOwn(transcript: String, expected: String) {
        #expect(SendCommand.strip(transcript) == expected)
    }

    @Test(arguments: [
        "I'll finish the report and send it.",
        "Please press enter",
        "Tell him to resend it",
        "See you tomorrow",
        "Send it later.",
        "",
    ])
    func leavesEverythingElse(transcript: String) {
        #expect(SendCommand.strip(transcript) == nil)
    }
}
