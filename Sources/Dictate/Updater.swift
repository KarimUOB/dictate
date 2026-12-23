import AppKit
import Combine
import DictateCore
import Sparkle

// MARK: - Updates: Sparkle, from the EdDSA-signed appcast on GitHub Releases

/// build.sh writes the feed and the public key into Info.plist only when it has the key: a build without
/// them never starts Sparkle, and About says updates aren't configured.
/// Sparkle checks once a day. "Install updates automatically": it downloads in the background and installs
/// when Dictate quits. "Just tell me": a found update waits in the menu; Sparkle's own window shows only
/// near launch or when asked, never over the user's work.
@MainActor final class Updater: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = Updater()
    /// The version a background check found, until the user looks at it.
    @Published private(set) var available: String?
    private var controller: SPUStandardUpdaterController?
    private var watches: [AnyCancellable] = []

    static var isConfigured: Bool {
        let info = Bundle.main.infoDictionary
        return (info?["SUFeedURL"] as? String)?.isEmpty == false && (info?["SUPublicEDKey"] as? String)?.isEmpty == false
    }

    /// This version's release notes on GitHub (a build that isn't a release: all of them).
    static var notesURL: URL {
        let base = "https://github.com/KarimUOB/dictate/releases"
        return URL(string: releaseVersion.map { "\(base)/tag/v\($0)" } ?? base)!
    }

    private static var releaseVersion: String? {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return !v.isEmpty && v.allSatisfy { $0.isNumber || $0 == "." } ? v : nil
    }

    /// The version, on the first launch after an update to a release. An update that installs by itself never shows
    /// Sparkle's window with its notes, so the app says so. Up to 0.9.7 no version was remembered: that is an update too.
    static func justUpdated(firstLaunch: Bool) -> String? {
        guard let v = releaseVersion else { return nil }
        let last = UserDefaults.standard.string(forKey: "lastVersion")
        UserDefaults.standard.set(v, forKey: "lastVersion")
        return last == v || firstLaunch ? nil : v
    }

    static func start() { shared.start() }
    static func checkNow() { shared.checkNow() }

    private func start() {
        guard controller == nil else { return }
        guard Self.isConfigured else { log("updates not configured in this build"); return }
        let c = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        let u = c.updater
        u.automaticallyChecksForUpdates = true // "Just tell me" needs the daily check too
        u.automaticallyDownloadsUpdates = Store.shared.settings.autoInstallUpdates
        c.startUpdater()
        controller = c
        watches = [
            Store.shared.$settings.map(\.autoInstallUpdates).removeDuplicates().dropFirst()
                .receive(on: RunLoop.main).sink { u.automaticallyDownloadsUpdates = $0 },
            // Sparkle's update window has its own "install automatically" box: keep the setting in step.
            u.publisher(for: \.automaticallyDownloadsUpdates).removeDuplicates().dropFirst()
                .receive(on: RunLoop.main).sink { on in
                    if Store.shared.settings.autoInstallUpdates != on { Store.shared.settings.autoInstallUpdates = on }
                },
        ]
    }

    /// Sparkle's window: checking, then the update or "you're up to date". Brings an update found in the
    /// background to the front.
    private func checkNow() {
        guard let controller else { return }
        NSApp.activate() // a menu-bar app: its windows show behind the front app otherwise
        controller.checkForUpdates(nil)
    }

    // MARK: SPUStandardUserDriverDelegate (gentle reminders). Sparkle calls these on the main thread.

    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Near launch (`immediateFocus`) Sparkle shows its window; any other time the update waits in the menu.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        available = update.displayVersionString
        log("update available; shown in the menu")
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { available = nil }
    func standardUserDriverWillFinishUpdateSession() { available = nil }
}
