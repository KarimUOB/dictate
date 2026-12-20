import Foundation

/// A dictionary word: the spelling to use, and what it may be heard as. JSON: `{term, aliases}`.
public struct DictEntry: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var term: String
    public var aliases: [String]
    enum CodingKeys: String, CodingKey { case term, aliases }
    public init(term: String, aliases: [String]) { self.term = term; self.aliases = aliases }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        term = try c.decode(String.self, forKey: .term)
        aliases = (try? c.decode([String].self, forKey: .aliases)) ?? []
    }
}

/// Say a trigger phrase, get saved text. JSON: `{trigger, text}`.
public struct Snippet: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var trigger: String
    public var text: String
    enum CodingKeys: String, CodingKey { case trigger, text }
    public init(trigger: String, text: String) { self.trigger = trigger; self.text = text }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        trigger = try c.decode(String.self, forKey: .trigger); text = try c.decode(String.self, forKey: .text)
    }
}

public enum Vocabulary {
    /// Limits: 100 terms, 8 aliases each, 50 characters. Whitespace collapsed, case-insensitive duplicates dropped.
    public static func cleaned(_ entries: [DictEntry]) -> [DictEntry] {
        var seen = Set<String>()
        var out: [DictEntry] = []
        for e in entries {
            let term = e.term.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard !term.isEmpty, term.count <= 50, seen.insert(term.lowercased()).inserted else { continue }
            var al: [String] = []
            for a in e.aliases {
                let v = a.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !v.isEmpty, v.count <= 50, seen.insert(v.lowercased()).inserted { al.append(v) }
            }
            var c = e
            c.term = term
            c.aliases = Array(al.prefix(8))
            out.append(c)
            if out.count == 100 { break }
        }
        return out
    }

    /// The dictionary as Parakeet's vocabulary boosting takes it: the cleaned terms and their aliases.
    public static func boostTerms(_ entries: [DictEntry]) -> [(text: String, aliases: [String])] {
        cleaned(entries).map { (text: $0.term, aliases: $0.aliases) }
    }

    /// Replace any alias with its term (whole words, any case).
    public static func applyAliases(_ text: String, _ entries: [DictEntry]) -> String {
        var t = text
        for e in cleaned(entries) {
            for a in e.aliases.sorted(by: { $0.count > $1.count }) {
                let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: a) + "(?![\\p{L}\\p{N}_])"
                guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
                t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t),
                                                withTemplate: NSRegularExpression.escapedTemplate(for: e.term))
            }
        }
        return t
    }

    public static func promptHint(_ entries: [DictEntry]) -> String {
        let list = cleaned(entries)
        guard !list.isEmpty else { return "" }
        let lines = list.map { e in
            e.aliases.isEmpty ? "- \(e.term)" : "- \(e.term) (may be heard as: \(e.aliases.joined(separator: ", ")))"
        }
        return "\n\nSpell these names and terms exactly as written here, and replace what they may be heard as:\n" + lines.joined(separator: "\n")
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// If the whole dictation is just a trigger phrase, return its text (pasted as-is, no cleanup).
    public static func exactSnippet(_ transcript: String, _ snippets: [Snippet]) -> String? {
        let n = norm(transcript)
        guard !n.isEmpty else { return nil }
        return snippets.first { !norm($0.trigger).isEmpty && norm($0.trigger) == n }?.text
    }

    /// Replace trigger phrases inside a longer dictation (any case, ignores punctuation between words).
    public static func expandSnippets(_ text: String, _ snippets: [Snippet]) -> String {
        var t = text
        for sn in snippets.sorted(by: { $0.trigger.count > $1.trigger.count }) {
            let words = norm(sn.trigger).split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            guard !words.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{N}_])" + words.joined(separator: "[\\s,.-]+") + "(?![\\p{L}\\p{N}_])"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t),
                                            withTemplate: NSRegularExpression.escapedTemplate(for: sn.text))
        }
        return t
    }

    /// `text` with {date}, {time} and {clipboard} (any case) filled in, in one pass: what `clipboard` returns is never
    /// filled again. Other {words} stay as they are. `clipboard` is called, once, only if the text uses it.
    public static func fillVariables(_ text: String, date: String, time: String, clipboard: () -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\{(date|time|clipboard)\\}", options: [.caseInsensitive]) else { return text }
        var out = "", last = text.startIndex, clip: String?
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            out += text[last..<r.lowerBound]
            switch text[r].dropFirst().dropLast().lowercased() {
            case "date": out += date
            case "time": out += time
            default:
                if clip == nil { clip = clipboard() }
                out += clip!
            }
            last = r.upperBound
        }
        return out + text[last...]
    }

    public static func snippetHint(_ snippets: [Snippet]) -> String {
        let triggers = snippets.map { $0.trigger.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !triggers.isEmpty else { return "" }
        return "\n\nThese are snippet trigger phrases. If the speaker says one, keep its words exactly as spoken (do not rephrase, merge or drop them): " + triggers.map { "\"\($0)\"" }.joined(separator: ", ")
    }
}
