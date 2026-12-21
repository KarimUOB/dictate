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
        ("شكرا لك. أرسل", "شكرا لك."),
        ("أرسل", ""),
        ("مرحبا. أَرسِلها", "مرحبا."),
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
        "سوف أرسل",
    ])
    func leavesEverythingElse(transcript: String) {
        #expect(SendCommand.strip(transcript) == nil)
    }

    @Test(arguments: [
        ("Scratch that. See you Tuesday.", "See you Tuesday."),
        ("Delete previous", ""),
        ("scratch that!", ""),
        ("Um, scratch that. Tuesday", "Tuesday"),
        ("Delete previous.\nSee you", "See you"),
        ("  Delete that? Fine", "Fine"),
        ("احذف السابق. مرحبا", "مرحبا"),
        ("أمسح", ""),
    ])
    func scratchStartsASentenceOfItsOwn(transcript: String, expected: String) {
        #expect(SendCommand.stripScratch(transcript) == expected)
    }

    @Test(arguments: [
        "Delete that file from the repo",
        "Delete that, please",
        "Scratch that idea.",
        "I said scratch that.",
        "See you Tuesday",
        "",
        "امسح السابقة",
        "احذف، ثم",
    ])
    func scratchLeavesEverythingElse(transcript: String) {
        #expect(SendCommand.stripScratch(transcript) == nil)
    }
}
