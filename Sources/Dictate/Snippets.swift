import Foundation
import Combine
import DictateCore

// MARK: - Snippets (say a trigger phrase, get saved text). Logic lives in DictateCore.Vocabulary.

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

    func exactMatch(_ transcript: String) -> String? { Vocabulary.exactSnippet(transcript, items) }
    func expand(_ text: String) -> String { Vocabulary.expandSnippets(text, items) }
    func promptHint() -> String { Vocabulary.snippetHint(items) }
}
