import Foundation

// MARK: - SendCommand: a dictation that ends by saying "send it" is sent, and the words aren't pasted

public enum SendCommand {
    private static let phrases = ["send it", "press enter", "hit enter"]

    /// `transcript` without its trailing spoken command, or nil when it doesn't end with one. The phrase must be its
    /// own sentence (the whole transcript, or after `.`, `!`, `?` or a line break), so "finish it and send it" is
    /// just words. The result has no trailing whitespace.
    public static func strip(_ transcript: String) -> String? {
        var t = Substring(transcript)
        while let last = t.last, last.isWhitespace || last.isPunctuation { t.removeLast() }
        for phrase in phrases where t.suffix(phrase.count).lowercased() == phrase {
            let before = t.dropLast(phrase.count)
            guard let last = before.last else { return "" }
            guard last.isWhitespace else { continue } // "resend it"
            let body = before.trimmingCharacters(in: .whitespacesAndNewlines)
            let newline = before.reversed().prefix { $0.isWhitespace }.contains { $0.isNewline }
            guard newline || ".!?".contains(body.last ?? "x") else { return nil }
            return body
        }
        return nil
    }
}
