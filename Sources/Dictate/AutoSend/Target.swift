import AppKit
import DictateCore
import NaturalLanguage

// MARK: - Target: the app a dictation goes to, captured when recording starts

struct Target {
    var bundleID: String
    var pid: pid_t
    var autoSend: Bool
    var autoSendFromURL = false // auto-send came from the tab's address alone: checked again before Enter
    var style: Style
}

/// NSAppleScript calls, one at a time, off the main thread.
private let tabQueue = DispatchQueue(label: "tab-url")

extension App {
    /// The front app and its rule. A browser tab's address is read afterwards by `checkTab`.
    func captureTarget() -> Target {
        let front = frontApp // not Dictate itself while its panel is open
        let id = front?.bundleIdentifier ?? "", pid = front?.processIdentifier ?? 0
        let s = Store.shared.settings
        // Never Enter into Dictate's own windows (the setup window's "Try it" box, Settings' fields).
        let mine = pid == getpid()
        return Target(bundleID: id, pid: pid,
                      autoSend: !mine && AutoSend.shouldSend(bundleID: id, tabURL: nil, rules: s.appRules, urls: s.autoSendURLs),
                      style: s.appRules.first { $0.bundleID == id }?.style ?? .standard)
    }

    /// Pastes into the dictation's app, bringing it to the front first if it isn't (waiting up to 0.5 s).
    /// If it has quit, or won't come to the front, the text goes to the clipboard instead (with a beep in
    /// that case): never into whatever app is in front. Returns once this paste has restored the
    /// clipboard, so the next paste can't overlap it.
    /// False when the text was only left on the clipboard (a notice says so).
    @MainActor @discardableResult func paste(_ text: String, into t: Target, spacing: Bool = false) async -> Bool {
        panel.close(handBack: false) // never into the panel: `t` comes to the front below
        guard let app = NSRunningApplication(processIdentifier: t.pid), !app.isTerminated else {
            Paster.copy(text)
            log("target gone")
            noticeCopied(openAccessibility: false)
            return false
        }
        if !app.isActive {
            app.activate()
            for _ in 0..<10 where !app.isActive { try? await Task.sleep(for: .milliseconds(50)) }
            guard app.isActive else {
                Paster.copy(text)
                Sounds.beep()
                log("target not brought to front; copied")
                noticeCopied(openAccessibility: false)
                return false
            }
        }
        var text = text
        if spacing {
            let before = await AXContext.textBeforeCursor(pid: t.pid, electron: Store.shared.settings.useContext)
            let joined = Spacing.joined(text, after: before, isName: { isName($0, in: text) })
            let spaced = joined.first == " " && text.first != " "
            if spaced { log("leading space added") }
            if (spaced ? String(joined.dropFirst()) : joined) != text { log("first word lower-cased") }
            text = joined
        }
        let sent = await pressEnterAfterPaste(t)
        typedSincePaste = false // before the paste: keys pressed while it settles count too
        let pasted = await Paster.paste(text, enter: sent, typingFallback: Store.shared.settings.typingFallback)
        if !pasted { noticeCopied(openAccessibility: true) }
        lastPaste = pasted && !Paster.typedLast ? (t.pid, sent, Date()) : nil
        learnable = pasted && spacing && !sent ? (t.pid, text, Date()) : nil
        return pasted
    }

    /// Enter after pasting, only if the dictation's app is in front: the paste goes to whatever app is
    /// frontmost, and Enter there could send a message or run a command. Sending that came from a web
    /// address needs the front tab to still be on one: the person may have switched tabs meanwhile.
    func pressEnterAfterPaste(_ t: Target) async -> Bool {
        guard t.autoSend else { return false }
        if t.autoSendFromURL {
            let s = Store.shared.settings, bundleID = t.bundleID
            let still = await withCheckedContinuation { c in
                tabQueue.async { c.resume(returning: AutoSend.shouldSend(bundleID: bundleID, tabURL: frontTabURL(bundleID), rules: s.appRules, urls: s.autoSendURLs)) }
            }
            guard still else { log("tab changed; no Enter"); return false }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == t.pid else {
            log("front app changed; no Enter")
            return false
        }
        return true
    }

    /// In a browser, reads the tab's address with AppleScript, which can block (the first time it
    /// waits on the Automation prompt), so off the main thread. A match turns auto-send on for this
    /// dictation, if it hasn't pasted yet. Skipped when no web addresses are set.
    func checkTab(of job: Job) {
        let s = Store.shared.settings
        guard !job.target.autoSend, !s.autoSendURLs.isEmpty, AutoSend.needsTabURL(bundleID: job.target.bundleID) else { return }
        let bundleID = job.target.bundleID, id = job.id
        tabQueue.async {
            let send = AutoSend.shouldSend(bundleID: bundleID, tabURL: frontTabURL(bundleID), rules: s.appRules, urls: s.autoSendURLs)
            DispatchQueue.main.async {
                guard send else { return }
                if let i = self.jobIndex(id) { self.jobs[i].target.autoSend = true; self.jobs[i].target.autoSendFromURL = true }
                else { self.waiting[id]?.target.autoSend = true; self.waiting[id]?.target.autoSendFromURL = true }
            }
        }
    }
}

/// Whether `word`, the first word of `text`, keeps its capital: the first word of a dictionary term, a noun
/// Apple's language model tags as a person, place or organisation ("Hi" is tagged as a place, Hawaii, but
/// is no noun), or a word the model doesn't know at all ("Dubai", "Google"), which is most likely a name.
@MainActor private func isName(_ word: String, in text: String) -> Bool {
    if WordDictionary.shared.entries.contains(where: { $0.term.split(separator: " ").first?.lowercased() == word.lowercased() }) { return true }
    if App.unknownWord(word.lowercased()) { return true } // the spell checker rejects it in lower case: "English", "Dubai", "Monday"
    let tagger = NLTagger(tagSchemes: [.nameType, .lexicalClass])
    tagger.string = text
    let name = tagger.tag(at: text.startIndex, unit: .word, scheme: .nameType).0
    let kind = tagger.tag(at: text.startIndex, unit: .word, scheme: .lexicalClass).0
    if kind == .otherWord { return true }
    return kind == .noun && (name == .personalName || name == .placeName || name == .organizationName)
}

/// The address of the browser's front tab. Blocks; never call on the main thread.
private func frontTabURL(_ bundleID: String) -> String? {
    let tab = bundleID == "com.apple.Safari" ? "current tab" : "active tab"
    var err: NSDictionary?
    let url = NSAppleScript(source: "tell application id \"\(bundleID)\" to get URL of \(tab) of front window")?
        .executeAndReturnError(&err).stringValue
    if let err { log("browser URL lookup failed (error \(err[NSAppleScript.errorNumber] ?? "?"))"); return nil }
    return url
}
