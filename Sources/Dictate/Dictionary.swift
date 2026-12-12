import Foundation
import Combine

// MARK: - Dictionary (terms + aliases), same shape as T3: [{term, aliases}]

struct DictEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var term: String
    var aliases: [String]
    enum CodingKeys: String, CodingKey { case term, aliases }
    init(term: String, aliases: [String]) { self.term = term; self.aliases = aliases }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        term = try c.decode(String.self, forKey: .term)
        aliases = (try? c.decode([String].self, forKey: .aliases)) ?? []
    }
}

final class WordDictionary: ObservableObject {
    static let shared = WordDictionary()
    private let url = appSupport.appendingPathComponent("dictionary.json")
    @Published var entries: [DictEntry] = [] { didSet { save() } }
    private var loading = false

    init() {
        loading = true
        if let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([DictEntry].self, from: d) { entries = e }
        loading = false
    }
    private func save() {
        guard !loading, let d = try? JSONEncoder().encode(entries) else { return }
        try? d.write(to: url, options: .atomic)
    }

    /// Cleaned list for T3's transcriber (same limits as T3: 100 terms, 8 aliases, 50 chars).
    func forTranscriber() -> [[String: Any]] {
        var seen = Set<String>()
        var out: [[String: Any]] = []
        for e in entries {
            let term = e.term.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard !term.isEmpty, term.count <= 50, seen.insert(term.lowercased()).inserted else { continue }
            var al: [String] = []
            for a in e.aliases {
                let v = a.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !v.isEmpty, v.count <= 50, seen.insert(v.lowercased()).inserted { al.append(v) }
            }
            out.append(["term": term, "aliases": Array(al.prefix(8))])
            if out.count == 100 { break }
        }
        return out
    }

    /// Replace any alias with its term (whole words, any case), like T3 does after cleanup.
    func applyAliases(_ text: String) -> String {
        var t = text
        for e in forTranscriber() {
            guard let term = e["term"] as? String, let aliases = e["aliases"] as? [String] else { continue }
            for a in aliases.sorted(by: { $0.count > $1.count }) {
                let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: a) + "(?![\\p{L}\\p{N}_])"
                guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
                t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t),
                                                withTemplate: NSRegularExpression.escapedTemplate(for: term))
            }
        }
        return t
    }

    func promptHint() -> String {
        let list = forTranscriber()
        guard !list.isEmpty else { return "" }
        let lines = list.map { e -> String in
            let term = e["term"] as! String
            let al = e["aliases"] as! [String]
            return al.isEmpty ? "- \(term)" : "- \(term) (may be heard as: \(al.joined(separator: ", ")))"
        }
        return "\n\nSpell these names and terms exactly as written here, and replace what they may be heard as:\n" + lines.joined(separator: "\n")
    }
}
