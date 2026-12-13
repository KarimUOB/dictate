/// The History page's header: how much was dictated, how fast, and the typing time it saved.
public struct Stats: Equatable, Sendable {
    public var words: Int
    public var wpm: Int
    public var minutesSaved: Int

    /// `duration`: the recording's length in seconds, nil for items saved before it was recorded.
    /// `wpm` counts only items with a duration. `minutesSaved` = typing every word at `typingWPM`,
    /// minus the time spent speaking, never below 0.
    public static func compute(items: [(text: String, duration: Double?)], typingWPM: Double = 40) -> Stats {
        func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
        let words = items.reduce(0) { $0 + count($1.text) }
        let timed = items.compactMap { i in i.duration.map { (words: count(i.text), seconds: $0) } }
        let seconds = timed.reduce(0) { $0 + $1.seconds }
        let wpm = seconds > 0 ? Double(timed.reduce(0) { $0 + $1.words }) / (seconds / 60) : 0
        let saved = Double(words) / typingWPM - seconds / 60
        return Stats(words: words, wpm: Int(wpm.rounded()), minutesSaved: Int(max(0, saved)))
    }
}
