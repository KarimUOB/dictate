import AppKit
import Combine
import DictateCore
import Foundation

// MARK: - Settings store: settings.json in appSupport, written atomically on every change.

@MainActor final class Store: ObservableObject {
    static let shared = Store()
    private let url = appSupport.appendingPathComponent("settings.json")
    @Published var settings: DictateCore.Settings { didSet { save() } }

    /// UserDefaults flag: Dictate has written (or read) settings.json on this Mac, so a missing one is
    /// rebuilt without the setup window.
    private static let v1Flag = "settingsV1Created"

    private init() {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(DictateCore.Settings.self, from: d) {
            settings = s
            Self.markV1()
            return
        }
        let fm = FileManager.default
        let hadFile = fm.fileExists(atPath: url.path)
        var keptAside = true
        if hadFile { // kept as settings.json.bad (replacing an older one), so nothing is lost
            let bad = appSupport.appendingPathComponent("settings.json.bad")
            try? fm.removeItem(at: bad)
            do {
                try fm.moveItem(at: url, to: bad)
                log("settings.json unreadable; moved to settings.json.bad, rebuilding it")
            } catch {
                keptAside = false
                log("settings.json unreadable and can't be moved aside (\(errorKind(error))); not overwriting it")
            }
        }
        // A v1 user whose settings.json was deleted or unreadable gets the defaults without the setup window.
        let start = SettingsStart.decide(
            v1Ran: (dictateHome == nil && UserDefaults.standard.bool(forKey: Self.v1Flag)) || hadFile // a test folder starts clean
                || fm.fileExists(atPath: appSupport.appendingPathComponent("settings.json.bad").path),
            historyExists: fm.fileExists(atPath: appSupport.appendingPathComponent("history.json").path))
        settings = .starting(start, installed: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
        log("settings rebuilt (\(start))")
        if keptAside { save() } // else the unreadable original stays as it is
    }

    private static func markV1() {
        if !UserDefaults.standard.bool(forKey: v1Flag) { UserDefaults.standard.set(true, forKey: v1Flag) }
    }

    func export(to dest: URL) throws { try write(to: dest) }

    /// Replaces the current settings (and saves them). Throws if the file is not a settings file
    /// (`Settings.fromFile`): any other JSON would otherwise reset everything to the defaults. `confirm` gets what
    /// the file switches on that matters (`importWarnings`) and returns false to stop. Returns whether it applied.
    func `import`(from src: URL, confirm: ([String]) -> Bool) throws -> Bool {
        let imported = try DictateCore.Settings.fromFile(Data(contentsOf: src))
        let warnings = imported.importWarnings(current: settings)
        guard warnings.isEmpty || confirm(warnings) else { return false }
        settings = imported
        return true
    }

    private func save() {
        do { try write(to: url); Self.markV1() } catch {
            let e = error as NSError
            log("settings save failed (\(e.domain) \(e.code))")
        }
    }

    private func write(to dest: URL) throws {
        try settings.fileData().write(to: dest, options: .atomic)
    }
}
