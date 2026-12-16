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
}
