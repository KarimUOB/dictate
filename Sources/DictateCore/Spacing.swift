// MARK: - Spacing: a space between two dictations pasted one after the other

public enum Spacing {
    private static let endings: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "\u{201D}", "\u{2019}", "%", "\u{2026}",
                                                  "\u{060C}", "\u{061B}", "\u{061F}"]
    private static let openings: Set<Character> = ["(", "[", "\u{201C}", "\u{2018}", "\"", "'", "$", "\u{20AC}", "\u{00A3}", "@", "#"]

    /// Whether text pasted right after `before` (the character left of the cursor; nil = none there, or
    /// unknown) should start with a space. A missing space is easier to live with than a wrong one, so
    /// anything unclear is a no.
    public static func needsLeadingSpace(after before: Character?, text: String) -> Bool {
        guard let before, let first = text.first else { return false }
        return (before.isLetter || before.isNumber || endings.contains(before))
            && (first.isLetter || first.isNumber || openings.contains(first))
    }

    private static let keepsCapital: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "english", "french", "arabic", "spanish", "german", "italian", "chinese", "japanese", "indian", "american", "british",
        "emirati", "egyptian", "european", "muslim", "christian", "christmas", "easter", "ramadan", "eid", "god",
    ]

    /// Whether a dictation pasted after `before` continues a sentence, so its first word loses its capital.
    /// Only when the first word is a plain capitalised one: not "I", "NASA", "McDonald", a day, a month or a name.
    public static func lowercasesFirst(after before: Character?, text: String, isName: (String) -> Bool) -> Bool {
        guard let before, before.isLetter || before.isNumber || before == "," || before == ";",
              let first = text.first, first.isUppercase else { return false }
        var word = ""
        for c in text {
            if c.isLetter { word.append(c) } else if c == "'" || c == "\u{2019}" { word.append(c) } else { break }
        }
        if word.hasPrefix("I'") || word.hasPrefix("I\u{2019}") { return false }
        while let last = word.last, last == "'" || last == "\u{2019}" { word.removeLast() }
        return word != "I" && !word.dropFirst().contains { $0.isUppercase }
            && !keepsCapital.contains(word.lowercased()) && !isName(word)
    }

    /// `text` as it should be pasted after `tail`, the few characters left of the cursor (nil = unknown): lower-cased
    /// first letter if `lowercasesFirst`, then a leading space if `needsLeadingSpace`. The space decision looks at
    /// the last character; the lower-case one at the last that is not a space or tab, so "hello " + "And" is "and".
    public static func joined(_ text: String, after tail: String?, isName: (String) -> Bool) -> String {
        let word = tail?.last { !" \t\u{00A0}".contains($0) }
        let body = lowercasesFirst(after: word, text: text, isName: isName) ? text.prefix(1).lowercased() + text.dropFirst() : text
        return needsLeadingSpace(after: tail?.last, text: text) ? " " + body : body
    }
}
