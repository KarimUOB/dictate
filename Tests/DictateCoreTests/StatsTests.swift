import DictateCore
import Testing

@Suite struct StatsTests {
    @Test func wordsCounted() {
        let s = Stats.compute(items: [("Hello world.", nil), ("one  two\nthree", 2), ("", 1)])
        #expect(s.words == 5)
    }

    @Test func wpmIgnoresItemsWithoutDuration() {
        // 4 words in 2 s = 120 wpm; the 6 words with no duration don't count towards the speed.
        let s = Stats.compute(items: [("a b c d e f", nil), ("one two three four", 2)])
        #expect(s.wpm == 120)
        #expect(Stats.compute(items: [("a b c", nil)]).wpm == 0)
    }

    @Test func minutesSavedNeverNegative() {
        #expect(Stats.compute(items: [("hi", 600)]).minutesSaved == 0)
        // 400 words at 40 wpm = 10 min to type, 1 min spoken: 9 min saved.
        let words = Array(repeating: "word", count: 400).joined(separator: " ")
        #expect(Stats.compute(items: [(words, 60)]).minutesSaved == 9)
    }
}
