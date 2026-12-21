import Testing
@testable import DictateCore

@Suite struct CorrectionsTests {
    private func find(_ pasted: String, _ now: String) -> String? {
        Corrections.find(pasted: pasted, now: now).flatMap { $0.similar ? "\($0.heard)>\($0.fixed)" : nil }
    }

    @Test(arguments: [
        ("Tell Kareem I said hi", "Tell Karim I said hi", "Kareem>Karim"),
        ("Tell Kareem I said hi", "Earlier text. Tell Karim I said hi. And more after", "Kareem>Karim"),
        ("Ask Clawed to review it", "Ask Claude to review it", "Clawed>Claude"),
        ("I bought an iphone today", "I bought an iPhone today", "iphone>iPhone"),
        ("Tell \"Kareem\", I said hi.", "Tell Karim, I said hi!", "Kareem>Karim"), // punctuation ignored
        ("Tell Kareem I said hi", "Tell Kari I said hi", "Kareem>Kari"), // mid-typing: the app waits for a pause
    ])
    func oneFixedWord(pasted: String, now: String, expected: String) {
        #expect(find(pasted, now) == expected)
    }

    @Test(arguments: [
        ("Tell Kareem I said hi", "Tell Kareem I said hi"), // unchanged
        ("Tell Kareem I said hi", "Tell Karim I said bye"), // two words changed
        ("It was a good day", "It was a great day"), // a rewording
        ("Hi Kareem", "Hi Karim"), // under three words
        ("Tell Kareem I said hi", "something else entirely here now"),
        ("Tell Kareem I said hi", "Tell Kareem I said hi. Tell Karim I said hi"), // one copy unchanged
    ])
    func nothingToLearn(pasted: String, now: String) {
        #expect(find(pasted, now) == nil)
    }

    @Test func aFixThatChangesTheNumberOfWords() {
        let a = Corrections.find(pasted: "I use Whisperflow every day", now: "I use Wispr Flow every day")
        #expect(a?.heard == "Whisperflow" && a?.fixed == "Wispr Flow" && a?.similar == true)
        let b = Corrections.find(pasted: "We run cooper netties in production", now: "We run Kubernetes in production")
        #expect(b?.heard == "cooper netties" && b?.fixed == "Kubernetes")
    }

    @Test func fourChangedWordsAreNotAFix() {
        #expect(Corrections.find(pasted: "one two alpha beta gamma delta six seven", now: "one two w x y z six seven") == nil)
        #expect(Corrections.find(pasted: "I use Whisperflow every day", now: "I use Whisperflow every day") == nil)
    }

    @Test func anotherWordIsReportedAsNotSimilar() {
        let fix = Corrections.find(pasted: "My name is Kellyanne today", now: "My name is Karim today")
        #expect(fix?.fixed == "Karim")
        #expect(fix?.similar == false)
    }

    @Test(arguments: [
        ("Tell Kareem I said hi", "Tell Karim I said hi", true),
        ("Kareem said hi today", "Karim said hi today", false), // starts the text
        ("Kareem said hi today", "Done. Karim said hi today", false), // starts a sentence
        ("Kareem said hi today", "Notes\nKarim said hi today", false), // starts a line
        ("Kareem said hi today", "and then Karim said hi today", true),
    ])
    func midSentence(pasted: String, now: String, expected: Bool) {
        #expect(Corrections.find(pasted: pasted, now: now)?.midSentence == expected)
    }
}
