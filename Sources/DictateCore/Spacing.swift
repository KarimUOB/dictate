// MARK: - Spacing: a space between two dictations pasted one after the other

public enum Spacing {
    private static let endings: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "\u{201D}", "\u{2019}", "%", "\u{2026}",
                                                  "\u{060C}", "\u{061B}", "\u{061F}"]
    private static let openings: Set<Character> = ["(", "[", "\u{201C}", "\u{2018}", "\"", "'"]

    /// Whether text pasted right after `before` (the character left of the cursor; nil = none there, or
    /// unknown) should start with a space. A missing space is easier to live with than a wrong one, so
    /// anything unclear is a no.
    public static func needsLeadingSpace(after before: Character?, text: String) -> Bool {
        guard let before, let first = text.first else { return false }
        return (before.isLetter || before.isNumber || endings.contains(before))
            && (first.isLetter || first.isNumber || openings.contains(first))
    }
}
