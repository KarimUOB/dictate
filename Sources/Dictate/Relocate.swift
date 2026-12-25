import AppKit
import DictateCore

/// Launched from a translocated path, Downloads or the Desktop: updates and launch at login break there,
/// so Dictate offers to move itself to Applications and reopen from there. Telling people to drag it
/// was not enough: they clicked past the alert at every launch.
enum Relocate {
    /// True when this copy should quit now: the one in Applications takes over.
    static func ifNeeded() -> Bool {
        guard InstallLocation.isTemporary(bundlePath: Bundle.main.bundlePath, home: NSHomeDirectory()) else { return false }
        log("running from a temporary place")
        let dest = URL(fileURLWithPath: InstallLocation.destination(
            home: NSHomeDirectory(), systemWritable: FileManager.default.isWritableFile(atPath: "/Applications")))
        let build = { (b: Bundle?) in b?.infoDictionary?["CFBundleVersion"] as? String }
        // The same or a newer Dictate is already there (this is a leftover download): open that one, no question.
        guard InstallLocation.shouldInstall(ourBuild: build(.main), existingBuild: build(Bundle(url: dest))) else {
            log("opening the copy in Applications")
            open(dest, replaced: false)
            return true
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Dictate to your Applications folder?"
        alert.informativeText = "Dictate can only update itself and start at login from there. It moves itself and reopens."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            try InstallLocation.install(from: Bundle.main.bundleURL, to: dest)
        } catch {
            log("move to Applications failed: \((error as NSError).domain) \((error as NSError).code)")
            let failed = NSAlert()
            failed.messageText = "Dictate couldn't move itself"
            failed.informativeText = "Drag Dictate into Applications in Finder, then open it from there."
            failed.addButton(withTitle: "OK")
            failed.runModal()
            return false
        }
        log("moved to Applications")
        open(dest, replaced: true)
        return true
    }

    /// Brings up the Dictate at `url`. `replaced`: its files were just replaced, so a Dictate still
    /// running from there is the old version and quits first.
    private static func open(_ url: URL, replaced: Bool) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != .current && $0.bundleURL?.standardizedFileURL.path == url.path }
        if replaced {
            running.forEach { $0.terminate() }
            let limit = Date().addingTimeInterval(5)
            while running.contains(where: { !$0.isTerminated }), Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            running.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -n starts it: we have the same bundle identifier, so a plain `open` could just activate us.
        // Without -n, the one already running from there is asked to show itself (its Settings window).
        p.arguments = replaced || running.isEmpty ? ["-n", url.path] : [url.path]
        do {
            try p.run()
            p.waitUntilExit()
        } catch { log("couldn't open the copy in Applications") }
    }
}
