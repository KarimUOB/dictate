import Foundation
import Combine

// MARK: - Snippets (say a trigger phrase, get saved text)

struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var trigger: String
    var text: String
    enum CodingKeys: String, CodingKey { case trigger, text }
    init(trigger: String, text: String) { self.trigger = trigger; self.text = text }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        trigger = try c.decode(String.self, forKey: .trigger); text = try c.decode(String.self, forKey: .text)
    }
}

final class Snippets: ObservableObject {
    static let shared = Snippets()
    private let url = appSupport.appendingPathComponent("snippets.json")
    @Published var items: [Snippet] = [] { didSet { save() } }
    private var loading = false
    init() {
        loading = true
        if let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([Snippet].self, from: d) { items = e }
        loading = false
    }
    private func save() {
        guard !loading, let d = try? JSONEncoder().encode(items) else { return }
        try? d.write(to: url, options: .atomic)
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// If the whole dictation is just a trigger phrase, return its text (pasted as-is, no cleanup).
    func exactMatch(_ transcript: String) -> String? {
        let n = Self.norm(transcript)
        guard !n.isEmpty else { return nil }
        return items.first { !Self.norm($0.trigger).isEmpty && Self.norm($0.trigger) == n }?.text
    }

    /// Replace trigger phrases inside a longer dictation (any case, ignores punctuation between words).
    func expand(_ text: String) -> String {
        var t = text
        for sn in items.sorted(by: { $0.trigger.count > $1.trigger.count }) {
            let words = Self.norm(sn.trigger).split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            guard !words.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{N}_])" + words.joined(separator: "[\\s,.-]+") + "(?![\\p{L}\\p{N}_])"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t),
                                            withTemplate: NSRegularExpression.escapedTemplate(for: sn.text))
        }
        return t
    }

    func promptHint() -> String {
        let triggers = items.map { $0.trigger.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !triggers.isEmpty else { return "" }
        return "\n\nThese are snippet trigger phrases. If the speaker says one, keep its words exactly as spoken (do not rephrase, merge or drop them): " + triggers.map { "\"\($0)\"" }.joined(separator: ", ")
    }
}
