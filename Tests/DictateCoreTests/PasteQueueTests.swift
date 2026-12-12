import DictateCore
import Foundation
import Testing

@Suite struct PasteQueueTests {
    private let a = UUID(), b = UUID(), c = UUID()

    /// "A=x" per paste, so results compare with ==.
    private func pastes(_ r: [(UUID, String)]) -> [String] {
        r.map { [a: "A", b: "B", c: "C"][$0.0, default: "?"] + "=" + $0.1 }
    }

    private func queue(_ ids: UUID...) -> PasteQueue {
        var q = PasteQueue()
        ids.forEach { q.enqueue($0) }
        return q
    }

    @Test func inOrderWhenFinishedInOrder() {
        var q = queue(a, b)
        #expect(pastes(q.complete(a, text: "a")) == ["A=a"])
        #expect(pastes(q.complete(b, text: "b")) == ["B=b"])
    }

    @Test func laterItemsWaitOnlyForEarlierOnes() {
        var q = queue(a, b, c)
        #expect(pastes(q.complete(b, text: "b")) == [])
        #expect(pastes(q.complete(a, text: "a")) == ["A=a", "B=b"]) // B doesn't wait for C
        #expect(pastes(q.complete(c, text: "c")) == ["C=c"])
    }

    @Test func timedOutItemPastesRaw() {
        var q = queue(a, b)
        #expect(pastes(q.complete(b, text: "b")) == [])
        #expect(pastes(q.fail(a, raw: "x")) == ["A=x", "B=b"])
    }

    @Test func cancelledItemDropsAndUnblocks() {
        var q = queue(a, b, c)
        #expect(pastes(q.complete(c, text: "c")) == [])
        #expect(pastes(q.cancel(b)) == [])
        #expect(pastes(q.complete(a, text: "a")) == ["A=a", "C=c"])
        var first = queue(a, b)
        #expect(pastes(first.complete(b, text: "b")) == [])
        #expect(pastes(first.cancel(a)) == ["B=b"])
    }

    @Test func unknownIdIgnored() {
        var q = queue(a)
        #expect(pastes(q.complete(UUID(), text: "z")) == [])
        #expect(pastes(q.fail(UUID(), raw: "z")) == [])
        #expect(pastes(q.cancel(UUID())) == [])
        #expect(pastes(q.complete(a, text: "a")) == ["A=a"])
        #expect(pastes(q.complete(a, text: "again")) == []) // pasted already: now unknown
    }

    @Test func firstResultWins() {
        var q = queue(a, b)
        #expect(pastes(q.fail(b, raw: "x")) == []) // e.g. skipped while cleaning
        #expect(pastes(q.complete(b, text: "b")) == []) // the cleaned answer arriving after the skip
        #expect(pastes(q.complete(a, text: "a")) == ["A=a", "B=x"])
    }
}
