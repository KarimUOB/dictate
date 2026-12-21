import Foundation

// MARK: - Corrections: the one word a person fixed by hand in a dictation just pasted

public enum Corrections {
    /// The word of `pasted` that `now` (the text around the cursor) has differently, when exactly one word was
    /// changed. nil when the text is unchanged, when more changed, or when the windows of `now` disagree about
    /// the change. Case counts ("iphone" -> "iPhone").
    /// `similar`: the change looks like a spelling of the same word, not another word ("good" -> "great").
    /// `midSentence`: the fixed word doesn't start a sentence or a line, so a capital on it means a name.
    public static func find(pasted: String, now: String) -> (heard: String, fixed: String, midSentence: Bool, similar: Bool)? {
        let p = words(pasted).map(\.core), n = words(now)
        guard p.count >= 3, n.count >= p.count else { return nil }
        var pair: (heard: String, fixed: String, midSentence: Bool)?
        for start in 0...(n.count - p.count) {
            var diff: Int?
            var many = false
            for k in p.indices where p[k] != n[start + k].core {
                if diff != nil { many = true; break }
                diff = k
            }
            if many { continue }
            guard let k = diff else { return nil } // unchanged somewhere
            let at = start + k
            var mid = false
            if at > 0 {
                let before = n[at - 1].raw
                mid = !".!?".contains(before.last ?? ".") && !now[before.endIndex..<n[at].raw.startIndex].contains(where: \.isNewline)
            }
            let found = (heard: p[k], fixed: n[at].core, midSentence: mid)
            if let pair, pair != found { return nil }
            pair = found
        }
        guard let pair else { return nil }
        return (pair.heard, pair.fixed, pair.midSentence, similar(pair.heard, pair.fixed))
    }

    /// The text's words: each as it stands in the text, and without the punctuation and symbols around it.
    private static func words(_ text: String) -> [(raw: Substring, core: String)] {
        let edge = CharacterSet.punctuationCharacters.union(.symbols)
        return text.split(whereSeparator: \.isWhitespace).map { (raw: $0, core: $0.trimmingCharacters(in: edge)) }.filter { !$0.core.isEmpty }
    }

    /// A fix of the same word (same letters, or a few characters apart), not "good" -> "great".
    private static func similar(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased(), b = b.lowercased()
        return a == b || distance(Array(a), Array(b)) <= max(2, max(a.count, b.count) / 2)
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }
}
