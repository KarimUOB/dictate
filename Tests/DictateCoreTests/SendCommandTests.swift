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
        ("Call me now. Send it.", "Call me now."),
        ("I think so. Send it.", "I think so."),
        ("See you then. Send it.", "See you then."),
        ("Let me know if that's ok. Send it.", "Let me know if that's ok."),
        ("When do you need it? Now. Send it.", "When do you need it? Now."),
        ("Okay. Send it.", "Okay."),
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
        "Check the email for typos. Then send it.",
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
        ("Um. Scratch that. Fine", "Fine"),
        ("No, scratch that. Fine", "Fine"),
        ("Okay, scratch that. Fine", "Fine"),
        ("Scratch that. -5 degrees", "-5 degrees"),
        ("Scratch that. (maybe)", "(maybe)"),
        ("Scratch that. @karim hi", "@karim hi"),
        ("احذف السابق. مرحبا", "مرحبا"),
        ("أمسح", ""),
        ("Scratch that, see you Tuesday.", "see you Tuesday."),
        ("Delete everything. See you Tuesday.", "See you Tuesday."),
        ("Um, delete everything.", ""),
        ("Clear everything. Hi", "Hi"),
        ("احذف الكل. مرحبا", "مرحبا"),
        ("امسح كل شيء", ""),
    ])
    func scratchStartsASentenceOfItsOwn(transcript: String, expected: String) {
        #expect(SendCommand.stripScratch(transcript)?.rest == expected)
    }

    @Test(arguments: [
        ("Scratch that. Hi", SendCommand.Scratch.everything),
        ("Delete everything. Hi", .everything),
        ("امسح", .everything),
        ("Delete previous. Hi", .last),
        ("احذف السابق. مرحبا", .last),
    ])
    func scratchTakesBackEverythingUnlessItSaysPrevious(transcript: String, expected: SendCommand.Scratch) {
        #expect(SendCommand.stripScratch(transcript)?.scratch == expected)
    }

    @Test(arguments: [
        "Delete that file from the repo",
        "Delete that, please",
        "Delete that. We don't need it.",
        "Okay. Scratch that.",
        "Scratch that idea.",
        "I said scratch that.",
        "See you Tuesday",
        "",
        "امسح السابقة",
        "احذف، ثم",
        "Delete everything in the build folder.",
        "Delete everything, including the tests.",
        "Delete everything after the first line.",
    ])
    func scratchLeavesEverythingElse(transcript: String) {
        #expect(SendCommand.stripScratch(transcript)?.rest == nil)
    }
}
