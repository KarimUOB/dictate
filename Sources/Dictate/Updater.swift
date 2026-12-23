import AppKit
import Combine
import DictateCore
import Sparkle

// MARK: - Updates: Sparkle, from the EdDSA-signed appcast on GitHub Releases

/// build.sh writes the feed and the public key into Info.plist only when it has the key: a build without
/// them never starts Sparkle, and About says updates aren't configured.
/// Sparkle checks once a day. "Install updates automatically": it downloads in the background and installs
/// when Dictate quits, or once nobody is at the Mac (`isAway`; a menu-bar app is rarely quit). "Just tell me": a found
/// update waits in the menu; Sparkle's own window shows only near launch or when asked, never over the user's work.
@MainActor final class Updater: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate, @preconcurrency SPUUpdaterDelegate {
    static let shared = Updater()
    /// The version a background check found, until the user looks at it, or one that is downloaded and waiting.
    @Published private(set) var available: String?
    private var controller: SPUStandardUpdaterController?
    private var watches: [AnyCancellable] = []
    /// A downloaded update, waiting for a quiet moment. Sparkle checks for nothing else until it is installed.
    @Published private(set) var installNow: (() -> Void)?
    private var idleTimer: Timer?
    private var lastWake = Date.distantPast
    private var dictating: () -> Bool = { false }
    private var windowOpen: () -> Bool = { false }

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

    /// Seconds since the last key press, click or mouse movement anywhere on this Mac.
    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) // ~0: any event
    }

    /// The display is asleep or the lock screen is up.
    static var screenOff: Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
            || (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    /// Runs `action` once somebody is at the Mac: after an update that installed while nobody was, a message would be missed.
    static func whenSomeoneIsHere(_ action: @escaping @MainActor () -> Void) {
        guard idleSeconds > 10 || screenOff else { action(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { whenSomeoneIsHere(action) }
    }

    /// An update never restarts Dictate while `dictating`, nor by itself while a window of Dictate's is open.
    static func start(dictating: @escaping () -> Bool, windowOpen: @escaping () -> Bool) {
        shared.dictating = dictating
        shared.windowOpen = windowOpen
        shared.start()
    }
    static func checkNow() { shared.checkNow() }

    private func start() {
        guard controller == nil else { return }
        guard Self.isConfigured else { log("updates not configured in this build"); return }
        let c = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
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
        if installNow != nil { offerRestart(); return } // Sparkle ignores a check while an update waits
        controller.checkForUpdates(nil)
    }

    // MARK: SPUUpdaterDelegate

    /// An automatic update is downloaded and would install at the next quit: from here it also installs, and Dictate
    /// opens again, once nobody is at the Mac or when the user asks for it.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        log("update \(item.displayVersionString) downloaded: installs when nobody is at the Mac, or on quit")
        installNow = install
        available = item.displayVersionString
        guard idleTimer == nil else { return true }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.installIfAway() }
        }
        let center = NSWorkspace.shared.notificationCenter
        // On battery the Mac can sleep a minute after its display does: don't wait for the timer.
        center.publisher(for: NSWorkspace.screensDidSleepNotification).sink { [weak self] _ in self?.installIfAway() }.store(in: &watches)
        center.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in self?.lastWake = Date() }.store(in: &watches)
        return true
    }

    private func installIfAway() {
        guard installNow != nil, Store.shared.settings.autoInstallUpdates, !dictating(), !windowOpen(),
              isAway(idle: Self.idleSeconds, screenOff: Self.screenOff, sinceWake: Date().timeIntervalSince(lastWake)) else { return }
        log("installing the update: nobody is at the Mac")
        install()
    }

    private func install() {
        let install = installNow
        installNow = nil // the timer keeps running: if this install fails, Sparkle offers the update again
        install?()
    }

    private func offerRestart() {
        let alert = NSAlert()
        alert.messageText = "Dictate \(available ?? "") is ready"
        alert.informativeText = "It's downloaded. Dictate closes and opens again in a few seconds."
        alert.addButton(withTitle: "Restart Dictate")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { installAfterDictation() }
    }

    private func installAfterDictation() {
        guard dictating() else { log("installing the update: asked to"); install(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.installAfterDictation() }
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
