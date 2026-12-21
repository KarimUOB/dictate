import Foundation

// MARK: - SendCommand: a dictation that ends by saying "send it" is sent, and the words aren't pasted;
// one that starts with "scratch that" replaces the one before it


public enum SendCommand {
    private static let phrases = ["send it", "press enter", "hit enter", "ارسل", "ارسلها", "ارسله"]
    private static let scratchPhrases = ["scratch that", "delete previous", "امسح السابق", "احذف السابق", "امسح", "احذف"] // longest first

    /// Lower case, and for Arabic the hamza forms folded to alef and the vowel marks dropped, so "أَرسل" is "ارسل".
    private static func fold(_ c: Character) -> Character {
        let s = String(c).lowercased().unicodeScalars.filter { !(0x064B...0x0652).contains($0.value) }
            .map { "أإآ".unicodeScalars.contains($0) ? "ا" : Character($0) }
        return s.first ?? c
    }

    /// Said on the way to the command: "… enough tokens. Um, okay, send it." They go with it. Real words ("now", "so",
    /// "then") never do: "Call me now. Send it." keeps its "now".
    private static let hesitations: Set<String> = ["um", "uh", "er", "erm", "hmm"]
    private static let leadIns: Set<String> = ["ok", "okay"]

    /// `transcript` without its trailing spoken command, or nil when it doesn't end with one. The phrase must be its
    /// own sentence (the whole transcript, or after `.`, `!`, `?` or a line break; filler words in between don't
    /// count), so "finish it and send it" is just words. The result has no trailing whitespace.
    public static func strip(_ transcript: String) -> String? {
        var t = Substring(transcript)
        while let last = t.last, last.isWhitespace || last.isPunctuation { t.removeLast() }
        for phrase in phrases where String(t.suffix(phrase.count).map(fold)) == phrase {
            var before = t.dropLast(phrase.count)
            guard let last = before.last else { return "" }
            guard last.isWhitespace else { continue } // "resend it"
            // Back over hesitations (even across their full stop) and lead-ins ("okay," but not "okay."), each a whole word.
            while true {
                var back = before.reversed().drop { $0.isWhitespace }
                let stop = back.first.flatMap { ",.".contains($0) ? $0 : nil }
                if stop != nil { back = back.dropFirst() }
                let word = String(back.prefix { $0.isLetter }.reversed()).lowercased()
                let rest = back.dropFirst(word.count)
                guard hesitations.contains(word) || (leadIns.contains(word) && stop != "."), rest.first.map({ !$0.isLetter && !$0.isNumber }) ?? true else { break }
                before = before.prefix(rest.count)
            }
            let body = before.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { return "" }
            let newline = before.reversed().prefix { $0.isWhitespace }.contains { $0.isNewline }
            guard newline || ".!?؟".contains(body.last ?? "x") else { return nil }
            return body
        }
        return nil
    }

    /// What follows a spoken "scratch that" / "delete previous" that starts `transcript` (may be ""), or nil when
    /// it doesn't. As with `strip`, the phrase must be its own sentence: "Delete that file" is just words.
    public static func stripScratch(_ transcript: String) -> String? {
        var t = Substring(transcript).drop { $0.isWhitespace }
        let word = t.prefix { $0.isLetter }.lowercased() // a lead-in: "Um, scratch that." "No, scratch that."
        let after = t.dropFirst(word.count)
        if hesitations.contains(word) { t = after.drop { $0.isWhitespace || $0 == "," || $0 == "." } }
        else if ["no", "ok", "okay"].contains(word), after.first == "," { t = after.dropFirst().drop { $0.isWhitespace } }
        for phrase in scratchPhrases where String(t.prefix(phrase.count).map(fold)) == phrase {
            let tail = t.dropFirst(phrase.count).drop { $0.isWhitespace && !$0.isNewline }
            guard let first = tail.first else { return "" }
            guard first.isNewline || ".!?؟".contains(first) else { continue }
            return String(tail.drop { $0.isWhitespace || ".!?؟,".contains($0) }) // "-5 degrees" keeps its sign
        }
        return nil
    }
}
