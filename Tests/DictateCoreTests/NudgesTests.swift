import Foundation
import Testing
@testable import DictateCore

@Suite struct NudgesTests {
    let now = Date(timeIntervalSince1970: 1_000_000_000)
    func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }

    @Test func mayShowTable() {
        let day = Nudges.again, gap = Nudges.gap
        let cases: [(shown: [String: [Date]], want: Bool)] = [
            ([:], true),
            (["lock": [ago(day + 1)]], true), // second showing, a day later
            (["lock": [ago(day - 60)]], false), // too soon for the same one
            (["lock": [ago(3 * day), ago(2 * day)]], false), // twice already
            (["snippet": [ago(gap - 60)]], false), // another nudge just showed
            (["snippet": [ago(gap + 60)]], true),
            (["snippet": [ago(gap - 60)], "lock": [ago(5 * day)]], false),
        ]
        for c in cases { #expect(Nudges.mayShow(.lock, shown: c.shown, now: now) == c.want, "\(c.shown)") }
    }

    @Test func fillers() {
        let cases: [(String, Bool)] = [
            ("So, um, I think so", true), ("UH what", true), ("Erm... yes", true), ("well er no", true),
            ("the forum is open", false), ("a summer day", false), ("Hello there", false), ("", false),
        ]
        for (text, want) in cases { #expect(Nudges.hasFillers(text) == want, "\(text)") }
    }

    @Test func repeatedText() {
        let long = "Thanks for reaching out, I will get back to you shortly."
        #expect(Nudges.isRepeated(long, in: [long, "other", long, long]))
        #expect(!Nudges.isRepeated(long, in: [long, long])) // twice
        #expect(Nudges.isRepeated(long, in: [long.uppercased(), " " + long + "\n", long])) // case and whitespace
        #expect(!Nudges.isRepeated("Yes.", in: ["Yes.", "Yes.", "Yes."])) // too short
        #expect(Nudges.isRepeated("Yes.", in: ["Yes.", "Yes.", "Yes."], min: 1))
    }
}
