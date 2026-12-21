import Foundation

// MARK: - SendCommand: a dictation that ends by saying "send it" is sent, and the words aren't pasted

public enum SendCommand {
    private static let phrases = ["send it", "press enter", "hit enter"]

    /// Said on the way to the command: "… enough tokens. Um, send it." They go with it.
    private static let fillers: Set<String> = ["um", "uh", "er", "erm", "hmm", "ok", "okay", "and", "so", "now", "then"]

    /// `transcript` without its trailing spoken command, or nil when it doesn't end with one. The phrase must be its
    /// own sentence (the whole transcript, or after `.`, `!`, `?` or a line break; filler words in between don't
    /// count), so "finish it and send it" is just words. The result has no trailing whitespace.
    public static func strip(_ transcript: String) -> String? {
        var t = Substring(transcript)
        while let last = t.last, last.isWhitespace || last.isPunctuation { t.removeLast() }
        for phrase in phrases where t.suffix(phrase.count).lowercased() == phrase {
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
            guard newline || ".!?".contains(body.last ?? "x") else { return nil }
            return body
        }
        return nil
    }
}
