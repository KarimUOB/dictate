import Foundation

/// Dictations paste in spoken order: a finished one waits only for the ones spoken before it.
/// The first result for an id wins; unknown, already settled and already pasted ids are ignored.
public struct PasteQueue {
    private var order: [UUID] = []             // not pasted yet, in spoken order
    private var results: [UUID: String?] = [:] // settled, waiting on an earlier one; nil = cancelled

    public init() {}

    /// Adds a dictation, in spoken order.
    public mutating func enqueue(_ id: UUID) { order.append(id) }

    /// `id` finished with `text`. Returns the pastes now unblocked, in order.
    public mutating func complete(_ id: UUID, text: String) -> [(UUID, String)] { settle(id, text) }

    /// `id` failed (e.g. its cleanup timed out): `raw` pastes in its place.
    public mutating func fail(_ id: UUID, raw: String) -> [(UUID, String)] { settle(id, raw) }

    /// `id` was cancelled: it is dropped, and the ones after it stop waiting for it.
    public mutating func cancel(_ id: UUID) -> [(UUID, String)] { settle(id, nil) }

    private mutating func settle(_ id: UUID, _ text: String?) -> [(UUID, String)] {
        guard order.contains(id), results[id] == nil else { return [] }
        results[id] = .some(text) // kept even when text is nil (cancelled)
        var ready: [(UUID, String)] = []
        while let first = order.first, let result = results.removeValue(forKey: first) {
            order.removeFirst()
            if let text = result { ready.append((first, text)) }
        }
        return ready
    }
}
