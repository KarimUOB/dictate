import Foundation
import Combine
import DictateCore

// MARK: - Dictionary (terms + aliases), same shape as T3: [{term, aliases}]. Logic lives in DictateCore.Vocabulary.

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
        Vocabulary.cleaned(entries).map { ["term": $0.term, "aliases": $0.aliases] }
    }

    func applyAliases(_ text: String) -> String { Vocabulary.applyAliases(text, entries) }
    func promptHint() -> String { Vocabulary.promptHint(entries) }
}
