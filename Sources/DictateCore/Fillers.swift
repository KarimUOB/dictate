import Foundation
import NaturalLanguage

/// Two things the clean-up AI can't be relied on for, done in code around it.
public enum Fillers {
    /// `text` without "um", "uh", "uhm" and "erm": they never mean anything, and the AI left them in about one
    /// dictation in seven. Words like "like" and "you know" stay for the AI: they often do mean something.
    /// "um" is a word in German and Portuguese, so those keep it. "uh-huh", "uh-oh" and "UM" are left alone.
    /// The text as it was when nothing else is in it.
    public static func strip(_ text: String) -> String {
        var sounds = "um+|uh+|uhm+|erm+"
        if umIsAWord(in: text) { sounds = "uh+|uhm+|erm+" }
        let sound = #"(?<![\p{L}\p{N}'’-])(?!UM\b|UH\b)(?i:"# + sounds + #")(?![\p{L}\p{N}'’-])"#
        var t = text
        // At the start of the text or of a sentence, or after a comma: its own punctuation goes with it.
        t = t.replacingOccurrences(of: #"(^|[.?!,:;\n])(\s*)"# + sound + #"[,.:…]*(?:\s+"# + sound + #"[,.:…]*)*"#, with: "$1", options: .regularExpression)
        // Inside a sentence: a full stop after it still ends the sentence.
        t = t.replacingOccurrences(of: #"\s+"# + sound + "[,:…]*", with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains(where: { $0.isLetter || $0.isNumber }) else { return text }
        guard t != text, let first = t.first, first.isLowercase, let was = text.first(where: \.isLetter), was.isUppercase else { return t }
        return first.uppercased() + t.dropFirst() // "Um for" -> "For"
    }

    /// Clearly German or Portuguese, judged without its "um"s: they alone make a short English phrase look like either.
    private static func umIsAWord(in text: String) -> Bool {
        let r = NLLanguageRecognizer()
        r.processString(text.replacingOccurrences(of: #"\bum+\b"#, with: "", options: [.regularExpression, .caseInsensitive]))
        let odds = r.languageHypotheses(withMaximum: 3)
        return max(odds[.german] ?? 0, odds[.portuguese] ?? 0) > 0.8
    }

    /// The AI now and then talks about its job instead of only doing it. What it wrote after "Cleaned version:",
    /// or nil when the answer is only talk. `raw`: words the speaker said themselves don't count.
    public static func withoutCommentary(_ answer: String, raw: String) -> String? {
        let said = raw.lowercased()
        if !said.contains("cleaned version"),
           let r = answer.range(of: #"cleaned (?:version|text|transcript):\**\s*"#, options: [.regularExpression, .caseInsensitive, .backwards]) {
            let rest = answer[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            return rest.isEmpty ? nil : rest
        }
        let talk = ["this transcript", "the transcript", "<transcript", "transcript text", "system reminder", "dictation cleanup", "dictate the message again", "i can't help with that"]
        return talk.contains { answer.lowercased().contains($0) && !said.contains($0) } ? nil : answer
    }
}
