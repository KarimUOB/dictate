import AppKit
import ApplicationServices
import DictateCore

// MARK: - Watchdog: Dictate never holds the Mac's keyboard hostage
// Every keystroke passes through the event tap, on the main thread. Two things can then freeze typing in every
// app: macOS stops all input when Accessibility is taken away while a tap is active (developer.apple.com/forums/
// thread/844416: no event announces it, so it has to be polled), and a main thread that hangs. Both are watched
// from a queue of its own, once a second.

enum Watchdog {
    /// What the app was stuck in at its last freeze: function names only, never what was said or typed.
    static let reportURL = appSupport.appendingPathComponent("last-freeze.txt")
    private static let queue = DispatchQueue(label: "watchdog", qos: .userInitiated)
    // Only touched on `queue`:
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?
    nonisolated(unsafe) private static var tap: CFMachPort?
    nonisolated(unsafe) private static var lost: (@MainActor () -> Void)?
    nonisolated(unsafe) private static var watch = HangWatch()
    nonisolated(unsafe) private static var answered = true
    nonisolated(unsafe) private static var checks = 0

    /// `permissionLost`: the tap was removed because a permission it needs is gone.
    static func start(permissionLost: @escaping @MainActor () -> Void) {
        queue.async {
            guard timer == nil else { return }
            lost = permissionLost
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
            t.setEventHandler { check() }
            t.resume()
            timer = t
        }
    }

    static func guardTap(_ t: CFMachPort) { queue.async { tap = t } }

    static var permitted: Bool { AXIsProcessTrusted() && CGPreflightListenEventAccess() }

    private static func check() {
        checks += 1
        if let t = tap, !permitted {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
            tap = nil
            note("permission removed: event tap taken out")
            let lost = lost
            DispatchQueue.main.async { lost?() }
        }
        switch watch.check(answered: answered) {
        case .none: break
        case .releaseKeys: if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        case .recovered:
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            note("not frozen any more")
        case .report:
            note("frozen: main thread not answering; writing last-freeze.txt")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            p.arguments = ["\(getpid())", "2", "-mayDie", "-file", reportURL.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run()
        case .restart: restart()
        }
        if answered {
            answered = false
            DispatchQueue.main.async { queue.async { answered = true } }
        }
    }

    /// Frozen for half a minute. A run that froze soon after launch would only freeze again: that one just quits.
    /// Sound muted for the recording comes back at the next launch (`AudioMute.onLaunch`).
    private static func restart() {
        let again = checks > 300
        note("frozen for 30 s: \(again ? "restarting" : "quitting")")
        if again {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "sleep 2; exec /usr/bin/open \"$0\"", Bundle.main.bundlePath]
            try? p.run()
        }
        usleep(200_000) // the log line lands
        _exit(1)
    }

    /// Logs without waiting: the frozen thread could be holding the log.
    private static func note(_ s: String) { DispatchQueue.global().async { log(s) } }
}
