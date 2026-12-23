import AppKit
import DictateCore

// MARK: - How the last run ended, and what this one costs
// All of it goes to dictate.log, which never holds what was said or typed.

@MainActor enum Diagnostics {
    /// Exists while the app runs. Still there at launch: the last run didn't quit by itself.
    private static var marker: URL { appSupport.appendingPathComponent("running") }
    private static var sigterm: DispatchSourceSignal?
    private static var usageTimer: Timer?

    /// At launch: the version, how the last run ended, and the start of the usage watch. After a crash,
    /// `offer` gets the pre-filled GitHub issue to offer; `froze` is called after a freeze the watchdog ended.
    static func launched(offerReport offer: @escaping @MainActor (URL) -> Void, froze: @escaping @MainActor () -> Void) {
        let info = Bundle.main.infoDictionary
        if let since = (try? FileManager.default.attributesOfItem(atPath: marker.path))?[.modificationDate] as? Date {
            // macOS writes the crash report a few seconds after the crash: look later, or a quick relaunch misses it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                MainActor.assumeIsolated {
                    let freeze = (try? FileManager.default.attributesOfItem(atPath: Watchdog.reportURL.path))?[.modificationDate] as? Date
                    guard let r = crashReport(after: since) else {
                        if let freeze, freeze > since { log("the last run froze: see last-freeze.txt"); froze(); return }
                        log("the last run didn't quit by itself: no crash report (force quit, power loss or a kill)")
                        return
                    }
                    var line = "the last run didn't quit by itself: crash report \(r.name)"
                    if let c = r.crash { line += ": \(c.what)" + (c.frames.isEmpty ? "" : " in " + c.frames.joined(separator: " < ")) }
                    log(line)
                    if let c = r.crash { offerReport(c, offer) }
                }
            }
        }
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        log("started \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

        // SIGTERM (an installer, `pkill`, logging out) would skip the normal quit: take it through it.
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { MainActor.assumeIsolated { log("asked to stop (SIGTERM)"); NSApp.terminate(nil) } }
        s.resume()
        sigterm = s

        // Every 30 s: a line only when Dictate (with the AI tools it ran) used more than a quarter of a core.
        var last = cpuSeconds(), lastTime = ProcessInfo.processInfo.systemUptime
        usageTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            let now = cpuSeconds(), time = ProcessInfo.processInfo.systemUptime
            let share = (now - last) / max(time - lastTime, 1)
            if share > 0.25 { log(String(format: "cpu %.0f%% of a core over %.0f s, peak memory %d MB", share * 100, time - lastTime, peakMemoryMB())) }
            last = now; lastTime = time
        }
        usageTimer?.tolerance = 5
    }

    /// A normal quit.
    static func quit() {
        log("quit")
        try? FileManager.default.removeItem(at: marker)
    }

    /// CPU time used so far by this process and by the helper processes that have finished.
    private static func cpuSeconds() -> Double {
        [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
            var u = rusage()
            getrusage(who, &u)
            return sum + Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
    }

    private static func peakMemoryMB() -> Int {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return u.ru_maxrss >> 20 // bytes on macOS
    }

    /// macOS's crash report for Dictate written after `since`: its file name and what it says (nil if unreadable).
    private static func crashReport(after since: Date) -> (name: String, crash: CrashReport.Crash?)? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let reports = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let mine = reports.filter { $0.lastPathComponent.hasPrefix("Dictate") && $0.pathExtension == "ips" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .filter { $0.1 > since }.max { $0.1 < $1.1 }
        guard let url = mine?.0 else { return nil }
        return (url.lastPathComponent, (try? String(contentsOf: url, encoding: .utf8)).flatMap { CrashReport.parse(ips: $0) })
    }

    /// Offers a pre-filled GitHub issue through `offer` (a pill message: an alert would take the keyboard
    /// from whatever the person is typing in). Nothing is sent from here.
    private static func offerReport(_ crash: CrashReport.Crash, _ offer: (URL) -> Void) {
        let info = Bundle.main.infoDictionary
        log("crash report offered")
        offer(CrashReport.issueURL(version: info?["CFBundleShortVersionString"] as? String ?? "?", build: info?["CFBundleVersion"] as? String ?? "?",
                                   macOS: ProcessInfo.processInfo.operatingSystemVersionString, crash: crash))
    }
}
