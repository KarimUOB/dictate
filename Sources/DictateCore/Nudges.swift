import Foundation

/// A tip shown in the pill at the moment a feature would have done better than what the person just did.
public enum Nudge: String, CaseIterable, Codable, Sendable { case autoSend, lock, newRecording, snippet, cleanup, codeStyle, editByVoice }

public enum Nudges {
    public static let gap: TimeInterval = 15 * 60 // between any two nudges
    public static let again: TimeInterval = 24 * 3600 // before the same one may show a second time
    public static let showings = 2 // each nudge at most twice, ever

    /// Whether `n` may be shown now. `shown`: per nudge, when it was shown (oldest first).
    public static func mayShow(_ n: Nudge, shown: [String: [Date]], now: Date) -> Bool {
        let mine = shown[n.rawValue] ?? []
        if mine.count >= showings { return false }
        if let last = mine.last, now.timeIntervalSince(last) < again { return false }
        return !shown.values.contains { $0.contains { now.timeIntervalSince($0) < gap } }
    }

    /// "Um", "uh", "er", "erm" as whole words, any case: what clean-up would take out.
    public static func hasFillers(_ transcript: String) -> Bool {
        transcript.split(whereSeparator: { !$0.isLetter }).contains { ["um", "uh", "er", "erm"].contains($0.lowercased()) }
    }

    /// The same text (ignoring case and surrounding whitespace), `min` characters or longer, at least `times` times in `texts`.
    public static func isRepeated(_ text: String, in texts: [String], times: Int = 3, min: Int = 40) -> Bool {
        let key = normalized(text)
        return key.count >= min && texts.filter { normalized($0) == key }.count >= times
    }

    private static func normalized(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}
