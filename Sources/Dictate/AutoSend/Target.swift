import AppKit
import DictateCore

// MARK: - Target: the app a dictation goes to, captured when recording starts

struct Target {
    var bundleID: String
    var pid: pid_t
    var autoSend: Bool
    var style: Style
}

/// NSAppleScript calls, one at a time, off the main thread.
private let tabQueue = DispatchQueue(label: "tab-url")

extension App {
    /// The front app and its rule. A browser tab's address is read afterwards by `checkTab`.
    func captureTarget() -> Target {
        let front = NSWorkspace.shared.frontmostApplication
        let id = front?.bundleIdentifier ?? ""
        let s = Store.shared.settings
        return Target(bundleID: id, pid: front?.processIdentifier ?? 0,
                      autoSend: AutoSend.shouldSend(bundleID: id, tabURL: nil, rules: s.appRules, urls: s.autoSendURLs),
                      style: s.appRules.first { $0.bundleID == id }?.style ?? .standard)
    }

    /// Enter after pasting, only if the dictation's app is still in front: the paste goes to
    /// whatever app is frontmost, and Enter there could send a message or run a command.
    func pressEnterAfterPaste() -> Bool {
        guard let t = currentTarget, t.autoSend else { return false }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == t.pid else {
            log("front app changed; no Enter")
            return false
        }
        return true
    }

    /// In a browser, reads the tab's address with AppleScript, which can block (the first time it
    /// waits on the Automation prompt), so off the main thread. A match turns auto-send on for this
    /// dictation, if it is still the current one. Skipped when no web addresses are set.
    func checkTab(of target: Target, generation gen: Int) {
        let s = Store.shared.settings
        guard !target.autoSend, !s.autoSendURLs.isEmpty, AutoSend.needsTabURL(bundleID: target.bundleID) else { return }
        let id = target.bundleID
        tabQueue.async {
            let send = AutoSend.shouldSend(bundleID: id, tabURL: frontTabURL(id), rules: s.appRules, urls: s.autoSendURLs)
            DispatchQueue.main.async {
                guard send, gen == self.generation else { return }
                self.currentTarget?.autoSend = true
            }
        }
    }
}

/// The address of the browser's front tab. Blocks; never call on the main thread.
private func frontTabURL(_ bundleID: String) -> String? {
    let tab = bundleID == "com.apple.Safari" ? "current tab" : "active tab"
    var err: NSDictionary?
    let url = NSAppleScript(source: "tell application id \"\(bundleID)\" to get URL of \(tab) of front window")?
        .executeAndReturnError(&err).stringValue
    if let err { log("browser URL lookup failed for \(bundleID) (error \(err[NSAppleScript.errorNumber] ?? "?"))"); return nil }
    return url
}
