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
        ("I have enough tokens. Um send it.", "I have enough tokens."), // fillers on the way to it
        ("Enough tokens. Um, okay, send it", "Enough tokens."),
        ("Enough tokens. Um. Send it.", "Enough tokens."),
        ("Okay, send it", ""),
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
        "I'll write it and then send it.",
        "Tell the forum to send it",
        "",
    ])
    func leavesEverythingElse(transcript: String) {
        #expect(SendCommand.strip(transcript) == nil)
    }
}
