import Foundation

/// Housekeeping on Dictate's folder in Application Support.
public enum DataFolder {
    /// Deletes everything inside `dir` and leaves `dir` itself. A missing folder is fine; throws if an item can't go
    /// (the rest are still tried).
    public static func clear(_ dir: URL) throws {
        let fm = FileManager.default
        var failure: Error?
        for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            do { try fm.removeItem(at: item) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    /// The .wav files under `dir` (any depth): how many, and their size on disk in bytes.
    public static func recordings(in dir: URL) -> (count: Int, bytes: Int64) {
        let files = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "wav" }
        let bytes = files.reduce(Int64(0)) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return (files.count, bytes)
    }
}
