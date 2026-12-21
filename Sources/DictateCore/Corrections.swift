import Foundation

// MARK: - Corrections: the one word a person fixed by hand in a dictation just pasted

public enum CorrectionOffer: Equatable, Sendable { case newWord(alias: String?), mishearing }

public enum Corrections {
    /// What to offer for a fix, or nil. `aliases`: the dictionary entry for `fixed` if there is one (its aliases), nil if none.
    /// `unknown`: whether a lower-cased word or phrase is no word in the person's languages.
    public static func offer(heard: String, fixed: String, midSentence: Bool, similar: Bool, aliases: [String]?, unknown: (String) -> Bool) -> CorrectionOffer? {
        guard fixed.contains(where: \.isLetter) else { return nil }
        let heardUnknown = unknown(heard.lowercased()), differs = heard.lowercased() != fixed.lowercased()
        if let aliases {
            guard differs, similar || heardUnknown, !aliases.contains(where: { $0.lowercased() == heard.lowercased() }) else { return nil }
            return .mishearing
        }
        // A capital on a close fix mid-sentence is a name; "there" -> "their" is not worth an entry.
        let name = similar && midSentence && fixed.first?.isUppercase == true && fixed.count > 2 && !fixed.contains { "'’".contains($0) }
        guard unknown(fixed.lowercased()) || name else { return nil }
        // A real word ("cat" -> "Kat") must never become a rewrite rule.
        return .newWord(alias: heardUnknown && differs ? heard : nil)
    }

    /// The words of `pasted` that `now` (the text around the cursor) has differently, when one stretch of up to
    /// three words was replaced by up to three ("Whisperflow" -> "Wispr Flow"). nil when the text is unchanged,
    /// when more changed, or when the windows of `now` disagree about the change. Case counts ("iphone" -> "iPhone").
    /// `similar`: the change looks like a spelling of the same words, not others ("good" -> "great").
    /// `midSentence`: the first fixed word doesn't start a sentence or a line, so a capital on it means a name.
    public static func find(pasted: String, now: String) -> (heard: String, fixed: String, midSentence: Bool, similar: Bool)? {
        let p = words(pasted).map(\.core), n = words(now)
        guard p.count >= 3, n.count >= p.count - 2 else { return nil }
        var best: (heard: String, fixed: String, midSentence: Bool, core: String)?
        var size = (Int.max, Int.max, Int.max) // unanchored?, letters apart, words: the best explanation is lowest
        for start in n.indices {
            for d in -2...2 {
                let end = start + p.count + d
                guard end > start, end <= n.count else { continue }
                let w = Array(n[start..<end])
                var a = 0 // unchanged words at the front, then at the back
                while a < min(p.count, w.count), p[a] == w[a].core { a += 1 }
                if a == p.count && d == 0 { return nil } // unchanged somewhere
                var b = 0
                while b < min(p.count, w.count) - a, p[p.count - 1 - b] == w[w.count - 1 - b].core { b += 1 }
                let heard = p[a..<(p.count - b)], fixed = w[a..<(w.count - b)]
                let anchored = a > 0 && b > 0 // an unchanged word on both sides: the change can't reach further
                // Words only added or only removed count when anchored: they explain the text, and are no fix (nil below).
                guard heard.count <= 3, fixed.count <= 3, a + b >= 2, anchored ? heard.count + fixed.count > 0 : !heard.isEmpty && !fixed.isEmpty else { continue }
                // Two edits with a word between them ("cream the bot" -> "Karim the boat") are no one fix.
                if heard.count > 1, heard.count == fixed.count, zip(heard, fixed).contains(where: { $0 == $1.core }) { continue }
                let core = fixed.map(\.core).joined(separator: " ")
                let score = (anchored ? 0 : 1, distance(Array(heard.joined().lowercased()), Array(core.filter { $0 != " " }.lowercased())), heard.count + fixed.count)
                guard score <= size else { continue }
                let at = start + a
                var mid = false
                if at > 0 {
                    let before = n[at - 1].raw
                    mid = !".!?".contains(before.last ?? ".") && !now[before.endIndex..<n[at].raw.startIndex].contains(where: \.isNewline)
                }
                let found = (heard: heard.joined(separator: " "), fixed: written(fixed.map(\.raw)), midSentence: mid, core: core)
                if score < size { size = score; best = found }
                else if let kept = best, kept != found { best = nil } // equally small, different: no telling which
            }
        }
        guard let best, !best.heard.isEmpty, !best.fixed.isEmpty else { return nil }
        return (best.heard, best.fixed, best.midSentence, similar(best.heard, best.core))
    }

    /// The words as the person wrote them, minus sentence punctuation at the edges: ".NET", "C#" and "U.S." stay.
    private static func written(_ raw: [Substring]) -> String {
        var t = Substring(raw.joined(separator: " "))
        while let f = t.first, "\"'“‘([{«¿¡".contains(f) { t.removeFirst() }
        while let l = t.last, ".,;:!?…\"'”’)]}»،؛؟".contains(l), l != "." || !t.dropFirst().dropLast().contains(".") { t.removeLast() } // "U.S." keeps its stop
        return String(t)
    }

    /// The text's words: each as it stands in the text, and without the punctuation and symbols around it.
    private static func words(_ text: String) -> [(raw: Substring, core: String)] {
        let edge = CharacterSet.punctuationCharacters.union(.symbols)
        return text.split(whereSeparator: \.isWhitespace).map { (raw: $0, core: $0.trimmingCharacters(in: edge)) }.filter { !$0.core.isEmpty }
    }

    /// A fix of the same word(s) (same letters, or a few characters apart), not "good" -> "great".
    private static func similar(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased().filter { $0 != " " }, b = b.lowercased().filter { $0 != " " }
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
