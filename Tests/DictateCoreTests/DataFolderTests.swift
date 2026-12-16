import DictateCore
import Foundation
import Testing

@Suite struct DataFolderTests {
    private func temp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("dictate-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("recordings/arabic"), withIntermediateDirectories: true)
        return d
    }

    @Test func clearEmptiesTheFolderAndKeepsIt() throws {
        let d = try temp()
        defer { try? FileManager.default.removeItem(at: d) }
        try Data("x".utf8).write(to: d.appendingPathComponent("history.json"))
        try Data("x".utf8).write(to: d.appendingPathComponent("recordings/a.wav"))
        try DataFolder.clear(d)
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).isEmpty)
        try DataFolder.clear(d.appendingPathComponent("missing")) // nothing there: fine
    }

    @Test func recordingsCountsWavFilesAtAnyDepth() throws {
        let d = try temp()
        defer { try? FileManager.default.removeItem(at: d) }
        #expect(DataFolder.recordings(in: d.appendingPathComponent("recordings")).count == 0)
        try Data(count: 5000).write(to: d.appendingPathComponent("recordings/a.wav"))
        try Data(count: 5000).write(to: d.appendingPathComponent("recordings/arabic/b.wav"))
        try Data(count: 5000).write(to: d.appendingPathComponent("recordings/notes.txt"))
        let r = DataFolder.recordings(in: d.appendingPathComponent("recordings"))
        #expect(r.count == 2)
        #expect(r.bytes >= 10000)
        #expect(DataFolder.recordings(in: d.appendingPathComponent("nope")).count == 0)
    }
}
