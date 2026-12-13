import Combine
import DictateCore
import Foundation

// MARK: - Settings store: settings.json in appSupport, written atomically on every change.

@MainActor final class Store: ObservableObject {
    static let shared = Store()
    private let url = appSupport.appendingPathComponent("settings.json")
    @Published var settings: DictateCore.Settings { didSet { save() } }

    private init() {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(DictateCore.Settings.self, from: d) {
            settings = s
            return
        }
        let fm = FileManager.default
        let hadFile = fm.fileExists(atPath: url.path)
        if hadFile { // kept as settings.json.bad (replacing an older one), so nothing is lost
            let bad = appSupport.appendingPathComponent("settings.json.bad")
            try? fm.removeItem(at: bad)
            do { try fm.moveItem(at: url, to: bad) } catch { log("settings.json.bad move failed: \(errorKind(error))") }
            log("settings.json unreadable; moved to settings.json.bad, rebuilding it")
        }
        // First run: carry over the UserDefaults the app used before settings.json existed.
        let ud = UserDefaults.standard
        let existing = hadFile || fm.fileExists(atPath: appSupport.appendingPathComponent("history.json").path)
            || ud.object(forKey: "cleanup") != nil
        settings = .migrated(existingUser: existing, oldCleanup: ud.object(forKey: "cleanup") as? Bool,
                             oldAutoSend: ud.object(forKey: "autoSend") as? Bool, t3Port: Self.t3Port())
        log("settings migrated (existing user: \(existing))")
        save()
    }

    /// T3 Code's local server port, for migrating its web address: server-runtime.json, or 3773.
    private static func t3Port() -> Int {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata/server-runtime.json")
        if let d = try? Data(contentsOf: url),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let p = j["port"] as? Int { return p }
        return 3773
    }

    func export(to dest: URL) throws { try write(to: dest) }

    /// Replaces the current settings (and saves them). Throws if the file is not a settings file.
    func `import`(from src: URL) throws {
        settings = try JSONDecoder().decode(DictateCore.Settings.self, from: Data(contentsOf: src))
    }

    private func save() {
        do { try write(to: url) } catch {
            let e = error as NSError
            log("settings save failed (\(e.domain) \(e.code))")
        }
    }

    private func write(to dest: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(settings).write(to: dest, options: .atomic)
    }
}
