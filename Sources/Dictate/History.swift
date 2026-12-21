import Combine
import DictateCore
import Foundation

// MARK: - History

struct Item: Codable, Identifiable {
    /// What made it. An edit's `raw` is the spoken instruction, not a transcript to clean. A re-clean is a
    /// dictation cleaned again from History (its `raw` is that dictation's transcript).
    enum Kind: String, Codable { case dictation, edit, translate, reclean }
    let text: String
    let raw: String
    let date: Date
    var kind = Kind.dictation
    var duration: Double? = nil // the recording's length in seconds; nil in items saved before it was kept

    var id: Date { date }
}

extension Item {
    /// Items from older versions have no kind or duration: a dictation of unknown length.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        raw = try c.decode(String.self, forKey: .raw)
        date = try c.decode(Date.self, forKey: .date)
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .dictation
        duration = try? c.decodeIfPresent(Double.self, forKey: .duration)
    }
}

/// The last `maxHistory` items. With "Save my dictations" off they live in memory only, for this run of the app.
@MainActor final class History: ObservableObject {
    private let url = appSupport.appendingPathComponent("history.json")
    @Published private(set) var items: [Item] = []
    private var memoryOnly = Set<Date>() // added with saving off: never written, even if saving is turned on later this run
    init() {
        if let d = try? Data(contentsOf: url), let i = try? JSONDecoder().decode([Item].self, from: d) { items = i }
    }
    func add(_ i: Item) {
        if !Store.shared.settings.saveHistory { memoryOnly.insert(i.date) }
        items.insert(i, at: 0)
        if items.count > maxHistory { items.removeLast(items.count - maxHistory) }
        save()
    }
    /// Also empties history.json, whether or not saving is on.
    func clear() { items = []; memoryOnly = []; try? FileManager.default.removeItem(at: url); save() }
    private func save() { if Store.shared.settings.saveHistory, let d = try? JSONEncoder().encode(items.filter { !memoryOnly.contains($0.date) }) { try? d.write(to: url, options: .atomic) } }
}
