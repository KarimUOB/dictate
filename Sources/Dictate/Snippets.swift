import AppKit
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

    func exactMatch(_ transcript: String) -> String? { Vocabulary.exactSnippet(transcript, filled) }
    func expand(_ text: String) -> String { Vocabulary.expandSnippets(text, filled) }

    /// The snippets with {date}, {time} and {clipboard} in their text filled in, as of now. Only snippet text is
    /// filled, never dictated words, and this runs after the AI clean-up: the clipboard never goes to the AI.
    private var filled: [Snippet] {
        let now = Date(), date = now.formatted(date: .long, time: .omitted), time = now.formatted(date: .omitted, time: .shortened)
        return items.map {
            Snippet(trigger: $0.trigger, text: Vocabulary.fillVariables($0.text, date: date, time: time) {
                NSPasteboard.general.string(forType: .string) ?? ""
            })
        }
    }
    func promptHint() -> String { Vocabulary.snippetHint(items) }
}
