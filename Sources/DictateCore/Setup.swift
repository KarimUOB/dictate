import Foundation

public extension DictationModel {
    /// The download's size in MB, shown wherever a model is offered; nil for Apple's (nothing to download).
    var downloadMB: Int? {
        switch self {
        case .apple: return nil
        case .parakeet(let id): return ["tdt-v2": 450, "tdt-v3": 460, "unified-en": 600][id]
        case .cohere: return 590
        }
    }

    /// "About 450 MB".
    var sizeText: String? { downloadMB.map { "About \($0) MB" } }
}

public enum DiskSpace {
    /// Room left on the disk after a download.
    public static let margin: Int64 = 1_000_000_000

    /// What a download of `mb` needs free: its size plus the margin.
    public static func needed(mb: Int) -> Int64 { Int64(mb) * 1_000_000 + margin }

    /// True when `available` bytes cover a download of `mb` MB plus the margin.
    public static func enough(available: Int64, mb: Int) -> Bool { available >= needed(mb: mb) }
}

public enum InstallLocation {
    /// Dictate is running from where it can't update itself or start at login: a translocated copy (a
    /// quarantined app opened from where it was downloaded) or straight from Downloads or the Desktop.
    public static func isTemporary(bundlePath: String, home: String) -> Bool {
        bundlePath.contains("/AppTranslocation/")
            || ["Downloads", "Desktop"].contains { bundlePath.hasPrefix("\(home)/\($0)/") }
    }

    /// Where Dictate moves itself. A standard (non-admin) user can't write to /Applications.
    public static func destination(home: String, systemWritable: Bool) -> String {
        systemWritable ? "/Applications/Dictate.app" : "\(home)/Applications/Dictate.app"
    }

    /// Whether our copy should replace what's at the destination: not when that one is the same or newer.
    /// `existingBuild` is nil when nothing is there (or it can't be read).
    public static func shouldInstall(ourBuild: String?, existingBuild: String?) -> Bool {
        guard let existingBuild, let old = Int(existingBuild), let new = ourBuild.flatMap({ Int($0) }) else { return true }
        return new > old
    }

    /// Copies the app to `destination` without its quarantine mark. It is copied beside it first, so a
    /// failed copy never damages an app already there.
    public static func install(from source: URL, to destination: URL) throws {
        let files = FileManager.default, folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(".Dictate-moving-\(UUID().uuidString).app")
        defer { try? files.removeItem(at: copy) } // nothing is left there once the move succeeded
        try files.copyItem(at: source, to: copy)
        // Failures are ignored: most files don't have the mark.
        removexattr(copy.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        for case let item as String in files.enumerator(atPath: copy.path) ?? .init() {
            removexattr("\(copy.path)/\(item)", "com.apple.quarantine", XATTR_NOFOLLOW)
        }
        // Not `fileExists`, which follows links and would miss a dangling one in the way.
        if (try? files.attributesOfItem(atPath: destination.path)) != nil { try files.removeItem(at: destination) }
        try files.moveItem(at: copy, to: destination)
    }
}
