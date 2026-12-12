import Foundation

// MARK: - History

struct Item: Codable {
    let text: String
    let raw: String
    let date: Date
}

final class History {
    private let url = appSupport.appendingPathComponent("history.json")
    private(set) var items: [Item] = []
    init() {
        if let d = try? Data(contentsOf: url), let i = try? JSONDecoder().decode([Item].self, from: d) { items = i }
    }
    func add(_ i: Item) {
        items.insert(i, at: 0)
        if items.count > maxHistory { items.removeLast(items.count - maxHistory) }
        save()
    }
    func clear() { items = []; save() }
    private func save() { if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: .atomic) } }
}
