import AppKit

// MARK: - How the last run ended, and what this one costs
// All of it goes to dictate.log, which never holds what was said or typed.

@MainActor enum Diagnostics {
    /// Exists while the app runs. Still there at launch: the last run didn't quit by itself.
    private static var marker: URL { appSupport.appendingPathComponent("running") }
    private static var sigterm: DispatchSourceSignal?
    private static var usageTimer: Timer?

    /// At launch: the version, how the last run ended, and the start of the usage watch.
    static func launched() {
        let info = Bundle.main.infoDictionary
        if let since = (try? FileManager.default.attributesOfItem(atPath: marker.path))?[.modificationDate] as? Date {
            log("the last run didn't quit by itself: " + (crashReport(after: since) ?? "no crash report (force quit, power loss or a kill)"))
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

    /// macOS's crash report for Dictate written after `since`: its name, what went wrong and where.
    private static func crashReport(after since: Date) -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let reports = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let mine = reports.filter { $0.lastPathComponent.hasPrefix("Dictate") && $0.pathExtension == "ips" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .filter { $0.1 > since }.max { $0.1 < $1.1 }
        guard let url = mine?.0 else { return nil }
        // An .ips file is a one-line JSON header, then the report as JSON.
        guard let text = try? String(contentsOf: url, encoding: .utf8), let nl = text.firstIndex(of: "\n"),
              let j = try? JSONSerialization.jsonObject(with: Data(text[nl...].utf8)) as? [String: Any] else {
            return "crash report \(url.lastPathComponent)"
        }
        let exception = j["exception"] as? [String: Any]
        let what = [exception?["type"], exception?["signal"]].compactMap { $0 as? String }.joined(separator: " ")
        let thread = (j["threads"] as? [[String: Any]])?.first { $0["triggered"] as? Bool == true }
        let frames = ((thread?["frames"] as? [[String: Any]]) ?? []).compactMap { $0["symbol"] as? String }.prefix(8)
        return "crash report \(url.lastPathComponent): \(what)" + (frames.isEmpty ? "" : " in " + frames.joined(separator: " < "))
    }
}
