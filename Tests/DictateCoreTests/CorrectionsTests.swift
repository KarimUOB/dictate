import Testing
@testable import DictateCore

@Suite struct CorrectionsTests {
    private func find(_ pasted: String, _ now: String) -> String? {
        Corrections.find(pasted: pasted, now: now).map { "\($0.heard)>\($0.fixed)" }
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
        ("Hi Kareem", "Hi Karim"), // under three words
        ("Tell Kareem I said hi", "something else entirely here now"),
        ("Tell Kareem I said hi", "Tell Kareem I said hi. Tell Karim I said hi"), // one copy unchanged
        ("we should ship the release today", "we should ship the new release today"), // an insertion
        ("we should ship the new release today", "we should ship the release today"), // a deletion
        ("tell cream the bot is ready", "tell Karim the boat is ready"), // two edits a word apart
    ])
    func nothingToLearn(pasted: String, now: String) {
        #expect(find(pasted, now) == nil)
    }

    @Test func aRewordingIsFoundButNotSimilar() {
        let fix = Corrections.find(pasted: "It was a good day", now: "It was a great day")
        #expect(fix?.fixed == "great")
        #expect(fix?.similar == false)
    }

    @Test(arguments: [
        ("alpha bravo charlie Whisperflow", "alpha bravo charlie Wispr Flow", "Whisperflow", "Wispr Flow"),
        ("Whisperflow alpha bravo charlie", "Wispr Flow alpha bravo charlie", "Whisperflow", "Wispr Flow"),
        ("alpha Whisperflow bravo charlie", "alpha Wispr Flow bravo charlie", "Whisperflow", "Wispr Flow"),
        ("alpha bravo Whisperflow charlie", "alpha bravo Wispr Flow charlie", "Whisperflow", "Wispr Flow"),
        ("we use dot net here", "we use .NET here", "dot net", ".NET"),
        ("we use see sharp here", "we use C# here", "see sharp", "C#"),
        ("we use c plus plus here", "we use C++ here", "c plus plus", "C++"),
        ("we are in U S now", "we are in U.S. now", "U S", "U.S."),
        ("we use dot net here", "we use .NET, here", "dot net", ".NET"),
    ])
    func fixedAsWritten(pasted: String, now: String, heard: String, fixed: String) {
        let fix = Corrections.find(pasted: pasted, now: now)
        #expect(fix?.heard == heard && fix?.fixed == fixed)
    }

    /// A fix that changes the number of words, at every position, alone or among other text.
    @Test func positionMatrix() {
        let base = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot"]
        let cases: [([String], [String])] = [(["Whisperflow"], ["Wispr", "Flow"]), (["cooper", "netties"], ["Kubernetes"])]
        for c in cases { for n in [3, 5] { for pos in 0...n {
            for (pre, post) in [("", ""), ("", " and then more typing"), ("Earlier sentence here. ", " Later sentence follows here.")] {
                var p = Array(base.prefix(n)), q = Array(base.prefix(n))
                p.insert(contentsOf: c.0, at: pos); q.insert(contentsOf: c.1, at: pos)
                let got = Corrections.find(pasted: p.joined(separator: " "), now: pre + q.joined(separator: " ") + post)
                #expect(got?.heard == c.0.joined(separator: " ") && got?.fixed == c.1.joined(separator: " "), "\(c) n=\(n) pos=\(pos) \(pre)|\(post)")
            } } } }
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

    private let known: Set<String> = ["karim", "cat", "tomorrow", "monday", "office", "dubai", "there", "their", "it"]

    @Test(arguments: [
        ("Kareem", "Karim", true, true, nil, CorrectionOffer.newWord(alias: "Kareem")),
        ("cat", "Kat", true, true, nil, .newWord(alias: nil)),
        ("tomorrow", "Monday", true, false, nil, nil),
        ("office", "Dubai", true, false, nil, nil),
        ("there", "their", true, true, nil, nil),
        ("caswey", "Kejue", true, true, ["Cashway"], .mishearing),
        ("Cashway", "Kejue", true, true, ["Cashway"], nil),
        ("it", "Kejue", true, false, ["Cashway"], nil),
        ("iphone", "iPhone", true, true, nil, .newWord(alias: nil)),
        ("one", "1", true, true, nil, nil), // no letter
    ])
    func offer(heard: String, fixed: String, mid: Bool, similar: Bool, aliases: [String]?, expected: CorrectionOffer?) {
        let unknown: (String) -> Bool = { !known.contains($0) }
        #expect(Corrections.offer(heard: heard, fixed: fixed, midSentence: mid, similar: similar, aliases: aliases, unknown: unknown) == expected)
    }
}
