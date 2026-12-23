import AppKit
import DictateCore

/// Terminals: where Code style keeps commands as they were said, and ⌃U clears the line.
let terminals: Set<String> = [
    "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
    "net.kovidgoyal.kitty", "co.zeit.hyper", "com.github.wez.wezterm",
]

extension App {
    /// A tip in the pill, for something the person just did that a feature would have done better. Rare by
    /// design (see `Nudges`); a click on its button is the answer, so that one never shows again. Logs only its name.
    func nudge(_ n: Nudge, _ text: String, button: String? = nil, action: (() -> Void)? = nil) {
        let s = Store.shared.settings
        guard s.showTips, jobs.isEmpty, !isRecording, Nudges.mayShow(n, shown: s.nudgesShown, now: Date()) else { return }
        Store.shared.settings.nudgesShown[n.rawValue, default: []].append(Date())
        log("nudge \(n.rawValue)")
        say(text, seconds: 10, icon: "lightbulb.fill", button: button, action: action.map { act in {
            Store.shared.settings.nudgesShown[n.rawValue] = Array(repeating: Date(), count: Nudges.showings)
            act()
        } })
    }

    /// After the paste has landed.
    func nudgeSoon(_ n: Nudge, _ text: String, button: String? = nil, action: (() -> Void)? = nil) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.nudge(n, text, button: button, action: action) }
    }

    func appName(_ bundleID: String, pid: pid_t) -> String {
        NSRunningApplication(processIdentifier: pid)?.localizedName
            ?? Store.shared.settings.appRules.first { $0.bundleID == bundleID }?.name
            ?? String(bundleID.split(separator: ".").last ?? "this app")
    }

    /// The first nudge that fits a dictation just pasted, if any: at most one per dictation.
    func nudgeAfterPaste(_ job: Job, text: String) {
        let s = Store.shared.settings, id = job.target.bundleID
        guard job.kind == .dictate, job.notice == nil else { return }
        let name = appName(id, pid: job.target.pid)
        var options: [(Nudge, String, String?, (() -> Void)?)] = []
        if job.hints.contains(.lock) {
            options.append((.lock, "Long one? While holding the shortcut, press Space to keep recording hands-free.", nil, nil))
        }
        if s.saveHistory, Nudges.isRepeated(text, in: history.items.map(\.text)) {
            options.append((.snippet, "You've dictated this three times. Save it as a snippet and say a short name instead.", "Open",
                            { [weak self] in self?.settingsNav.vocabularySnippets = true; self?.openSettings(page: .vocabulary) }))
        }
        if job.hints.contains(.cleanup) {
            options.append((.cleanup, "AI cleanup takes out the ums and fixes punctuation.", "Set up",
                            { [weak self] in self?.openSettings(page: .cleanup) }))
        }
        if terminals.contains(id), s.cleanupEnabled, !s.appRules.contains(where: { $0.bundleID == id }) {
            options.append((.codeStyle, "In \(name), Code style keeps commands exactly as you say them.", "Use it", { [weak self] in
                Store.shared.settings.appRules.append(AppRule(bundleID: id, name: name, autoSend: false, style: .code))
                self?.say("Code style is on for \(name)")
            }))
        }
        if job.hints.contains(.editByVoice), !s.shortcuts.contains(where: { $0.action == .edit }), s.providerProblem == nil {
            options.append((.editByVoice, "Text selected? An Edit shortcut changes it by voice: “make this shorter”.", "Add",
                            { [weak self] in self?.openSettings(page: .shortcuts) }))
        }
        guard let o = options.first(where: { Nudges.mayShow($0.0, shown: s.nudgesShown, now: Date()) }) else { return }
        nudgeSoon(o.0, o.1, button: o.2, action: o.3)
    }

    /// Return was the first key after a paste: the third time in one app, offer to press it for the person.
    func countEnterAfterPaste() {
        guard let last = lastPaste, !last.sent, Date().timeIntervalSince(last.at) < 15, last.pid != getpid(),
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == last.pid,
              let id = app.bundleIdentifier else { return }
        enterCounts[id, default: 0] += 1
        guard enterCounts[id]! >= 3, !Store.shared.settings.appRules.contains(where: { $0.bundleID == id && $0.autoSend }) else { return }
        let name = appName(id, pid: last.pid)
        nudgeSoon(.autoSend, "You press Enter after dictating in \(name). Dictate can press it for you.", button: "Turn on") { [weak self] in
            var rules = Store.shared.settings.appRules
            if let i = rules.firstIndex(where: { $0.bundleID == id }) {
                rules[i].autoSend = true
            } else {
                rules.append(AppRule(bundleID: id, name: name, autoSend: true, style: .standard))
            }
            Store.shared.settings.appRules = rules
            self?.say("Auto-send is on for \(name)")
        }
    }
}
