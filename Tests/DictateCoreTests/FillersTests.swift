import Testing
@testable import DictateCore

@Suite struct FillersTests {
    @Test(arguments: [
        ("Um for does that mean it goes to ops?", "For does that mean it goes to ops?"),
        ("Uh review the calls.", "Review the calls."),
        ("Um. Uh, okay.", "Okay."),
        ("He couldn't close it uh and he had to restart.", "He couldn't close it and he had to restart."),
        ("Make that the icon instead. Um And put a K on it, um Another thing", "Make that the icon instead. And put a K on it, Another thing"),
        ("I think it's uh. Next one", "I think it's. Next one"),
        ("I was, um, thinking", "I was, thinking"),
        ("We asked them Um: like, now", "We asked them like, now"),
        ("on web uh on the web calls", "on web on the web calls"),
        ("Ummm yes", "Yes"),
        ("Um okay", "Okay"),
        ("Um send it to Karim", "Send it to Karim"),
    ])
    func hesitationsGo(raw: String, expected: String) { #expect(Fillers.strip(raw) == expected) }

    @Test(arguments: [
        "Uh-huh, that works.", "Uh-oh, it broke.", "She studies at UM in Miami.", "The umbrella is in the hum of the drum.",
        "I like it, you know.", "Um", "um, uh.", "",
        "Wir treffen uns heute Abend um acht Uhr vor dem Restaurant.",
        "Eu quero comprar um carro novo para a minha família.",
    ])
    func realWordsStay(raw: String) { #expect(Fillers.strip(raw) == raw) }

    @Test func theAnswerAfterItsOwnCommentIsKept() {
        let talk = "Okay, on web uh on calls.\n\nWait, that doesn't look right. Cleaned version:\n\nTest on calls."
        #expect(Fillers.withoutCommentary(talk, raw: "Okay on web uh on calls") == "Test on calls.")
    }

    @Test func anAnswerThatIsOnlyTalkIsNoAnswer() {
        #expect(Fillers.withoutCommentary("I'm not sure this transcript is meant for me to clean.", raw: "so glitch tip") == nil)
        #expect(Fillers.withoutCommentary("I'm sorry, but I can't help with that. I'm a dictation cleanup tool.", raw: "so glitch tip") == nil)
    }

    @Test func theSpeakersOwnWordsAreNotCommentary() {
        #expect(Fillers.withoutCommentary("Send me the transcript.", raw: "uh send me the transcript") == "Send me the transcript.")
        #expect(Fillers.withoutCommentary("Here is the cleaned version: v2.", raw: "here is the cleaned version v2") == "Here is the cleaned version: v2.")
        #expect(Fillers.withoutCommentary("Review the calls.", raw: "review the calls") == "Review the calls.")
    }
}
