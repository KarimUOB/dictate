import Foundation

// MARK: - SendCommand: a dictation that ends by saying "send it" is sent, and the words aren't pasted;
// one that starts with "scratch that" replaces the one before it


public enum SendCommand {
    private static let phrases = ["send it", "press enter", "hit enter", "ارسل", "ارسلها", "ارسله"]
    private static let scratchPhrases = ["scratch that", "delete that", "delete previous", "امسح السابق", "احذف السابق", "امسح", "احذف"] // longest first

    /// Lower case, and for Arabic the hamza forms folded to alef and the vowel marks dropped, so "أَرسل" is "ارسل".
    private static func fold(_ c: Character) -> Character {
        let s = String(c).lowercased().unicodeScalars.filter { !(0x064B...0x0652).contains($0.value) }
            .map { "أإآ".unicodeScalars.contains($0) ? "ا" : Character($0) }
        return s.first ?? c
    }

    /// Said on the way to the command: "… enough tokens. Um, send it." They go with it.
    private static let fillers: Set<String> = ["um", "uh", "er", "erm", "hmm", "ok", "okay", "and", "so", "now", "then"]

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
            // Back over fillers and the commas and full stops around them, as long as each is a whole word.
            while true {
                let trimmed = before.reversed().drop { $0.isWhitespace || $0 == "," || $0 == "." }
                let word = String(trimmed.prefix { $0.isLetter }.reversed()).lowercased()
                let rest = trimmed.dropFirst(word.count)
                guard !word.isEmpty, fillers.contains(word), rest.first.map({ !$0.isLetter && !$0.isNumber }) ?? true else { break }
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
        let word = t.prefix { $0.isLetter }.lowercased() // a filler before it, "Um, scratch that."
        if fillers.contains(word) { t = t.dropFirst(word.count).drop { $0.isWhitespace || $0 == "," } }
        for phrase in scratchPhrases where String(t.prefix(phrase.count).map(fold)) == phrase {
            let tail = t.dropFirst(phrase.count).drop { $0.isWhitespace && !$0.isNewline }
            guard let first = tail.first else { return "" }
            guard first.isNewline || ".!?؟".contains(first) else { continue }
            return String(tail.drop { $0.isWhitespace || $0.isPunctuation })
        }
        return nil
    }
}
