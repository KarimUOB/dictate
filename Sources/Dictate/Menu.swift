import AppKit
import DictateCore
import SwiftUI

extension App {
    // MARK: Icon & menu

    func updateIcon() {
        DispatchQueue.main.async {
            let name: String
            switch self.jobs.last?.stage {
            case nil: name = "mic"
            case .recording: name = "mic.fill"
            case .transcribing: name = "waveform"
            case .cleaning: name = "sparkles"
            }
            let img = NSImage(systemSymbolName: name, accessibilityDescription: "Dictate")
            img?.isTemplate = true
            self.statusItem.button?.image = img
            self.statusItem.button?.appearsDisabled = false
        }
    }

    @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state: String
        let s = Store.shared.settings
        switch jobs.last?.stage {
        case nil:
            let keys = s.shortcuts.filter { $0.action == .dictate }.map { $0.trigger.title }
            state = tap == nil ? "Hotkey off: allow Accessibility, then click Retry"
                : keys.isEmpty ? "Ready (no dictate shortcut)" : "Ready (\(keys.joined(separator: " / ")))"
        case .recording: state = "Recording…"
        case .transcribing: state = "Transcribing…"
        case .cleaning: state = s.tapWhileProcessing == .skipCleanup ? "Cleaning up… (tap to skip)" : "Cleaning up…"
        }
        menu.addItem(withTitle: state, action: nil, keyEquivalent: "")
        if tap == nil { menu.addItem(item("Retry hotkey", #selector(retryTap))) }
        // Temporary home for Arabic until the Settings window (Task 13).
        if !Store.shared.settings.arabicEnabled {
            menu.addItem(item("Add Arabic…", #selector(addArabic)))
        } else {
            let status = arabicEngine.isReady ? "" : arabicEngine.isPreparing ? " (downloading…)" : " (not ready)"
            let a = item("Arabic" + status, #selector(toggleArabic)); a.state = Store.shared.settings.arabicActive ? .on : .off
            menu.addItem(a)
        }
        menu.addItem(.separator())
        let c = item("AI cleanup", #selector(toggleCleanup)); c.state = s.cleanupEnabled ? .on : .off
        menu.addItem(c)
        // Temporary home for the provider until the Settings window (Task 13).
        for p in [Provider.claude, .codex] {
            let found = cleaners[p]?.isInstalled ?? false
            let pi = item((p == .claude ? "Claude" : "Codex") + (found ? "" : " (not found)"), #selector(pickProvider(_:)))
            pi.representedObject = p.rawValue; pi.indentationLevel = 1; pi.state = s.provider == p ? .on : .off
            menu.addItem(pi)
        }
        // Temporary home for "Tap while processing" until the Settings window (Task 13).
        menu.addItem(withTitle: "Tap while processing:", action: nil, keyEquivalent: "")
        for (mode, title) in [(TapWhileProcessing.skipCleanup, "Skip cleanup, paste raw"), (.newRecording, "Start a new recording")] {
            let ti = item(title, #selector(pickTapWhileProcessing(_:)))
            ti.representedObject = mode.rawValue; ti.indentationLevel = 1; ti.state = s.tapWhileProcessing == mode ? .on : .off
            menu.addItem(ti)
        }
        menu.addItem(shortcutsItem(s.shortcuts))
        menu.addItem(item("Dictionary & Snippets… (\(WordDictionary.shared.entries.count) words, \(Snippets.shared.items.count) snippets)", #selector(openDictionary)))
        menu.addItem(.separator())
        if history.items.isEmpty {
            menu.addItem(withTitle: "No transcripts yet", action: nil, keyEquivalent: "")
        } else {
            menu.addItem(withTitle: "Click to copy · hold ⌥ to add a word to the dictionary", action: nil, keyEquivalent: "")
            let df = DateFormatter(); df.dateFormat = "HH:mm"
            for (i, h) in history.items.prefix(30).enumerated() {
                let flat = h.text.replacingOccurrences(of: "\n", with: " ")
                let title = flat.count > 70 ? String(flat.prefix(70)) + "…" : flat
                let mi = item("\(df.string(from: h.date))  \(title)", #selector(copyItem(_:)))
                mi.tag = i; mi.toolTip = h.text
                // Hold Option while the menu is open to turn each row into "Add word…".
                let alt = item("Add word from: \(title)", #selector(addWordFrom(_:)))
                alt.tag = i; alt.isAlternate = true; alt.keyEquivalentModifierMask = .option
                if h.raw != h.text {
                    let sub = NSMenu()
                    let cl = item("Copy cleaned", #selector(copyItem(_:))); cl.tag = i
                    let rw = item("Copy raw transcript", #selector(copyRaw(_:))); rw.tag = i
                    let aw = item("Add word to dictionary…", #selector(addWordFrom(_:))); aw.tag = i
                    sub.addItem(cl); sub.addItem(rw); sub.addItem(.separator()); sub.addItem(aw)
                    mi.submenu = sub
                    menu.addItem(mi)
                } else {
                    menu.addItem(mi)
                    menu.addItem(alt)
                }
            }
            menu.addItem(item("Clear history", #selector(clearHistory)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit Dictate", #selector(quit)))
    }

    /// Temporary home for the shortcuts until the Settings window (Task 13 moves the recorder there and
    /// removes this): each action's shortcuts, each with Remove, and "Record new…".
    @MainActor func shortcutsItem(_ shortcuts: [ShortcutBinding]) -> NSMenuItem {
        let sub = NSMenu()
        for action in Action.allCases {
            sub.addItem(withTitle: action.title, action: nil, keyEquivalent: "")
            for b in shortcuts where b.action == action {
                let bi = NSMenuItem(title: "\(b.trigger.title) · \(b.mode.title)", action: nil, keyEquivalent: "")
                bi.indentationLevel = 1
                let remove = item("Remove", #selector(removeShortcut(_:))); remove.representedObject = b
                bi.submenu = NSMenu(); bi.submenu?.addItem(remove)
                sub.addItem(bi)
            }
            let new = item("Record new…", #selector(recordShortcut(_:)))
            new.representedObject = action.rawValue; new.indentationLevel = 1
            sub.addItem(new)
        }
        let m = NSMenuItem(title: "Shortcuts", action: nil, keyEquivalent: ""); m.submenu = sub
        return m
    }

    func item(_ t: String, _ s: Selector) -> NSMenuItem {
        let m = NSMenuItem(title: t, action: s, keyEquivalent: ""); m.target = self; return m
    }

    @objc func toggleCleanup() { Store.shared.settings.cleanupEnabled.toggle() }
    @objc func pickProvider(_ s: NSMenuItem) {
        if let raw = s.representedObject as? String, let p = Provider(rawValue: raw) { Store.shared.settings.provider = p }
    }
    @objc func pickTapWhileProcessing(_ s: NSMenuItem) {
        if let raw = s.representedObject as? String, let m = TapWhileProcessing(rawValue: raw) { Store.shared.settings.tapWhileProcessing = m }
    }
    @objc func removeShortcut(_ s: NSMenuItem) {
        if let b = s.representedObject as? ShortcutBinding { Store.shared.settings.shortcuts.removeAll { $0 == b } }
    }
    @objc func recordShortcut(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let action = Action(rawValue: raw) else { return }
        shortcutWindow?.close()
        let w = NSWindow(contentViewController: NSHostingController(rootView: NewShortcutView(action: action) { [weak self] b in
            if let b { // one action per trigger: a new shortcut replaces the trigger's old one
                Store.shared.settings.shortcuts = Store.shared.settings.shortcuts.filter { $0.trigger != b.trigger } + [b]
            }
            self?.shortcutWindow?.close()
        }))
        w.title = "New Shortcut"
        w.isReleasedWhenClosed = false
        w.center()
        shortcutWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
    @objc func toggleArabic() { Store.shared.settings.arabicActive.toggle() }
    @objc func addArabic() {
        Store.shared.settings.arabicEnabled = true
        prepareArabic()
    }
    @objc func copyItem(_ s: NSMenuItem) { if s.tag < history.items.count { Paster.copy(history.items[s.tag].text) } }
    @objc func copyRaw(_ s: NSMenuItem) { if s.tag < history.items.count { Paster.copy(history.items[s.tag].raw) } }
    @objc func clearHistory() { history.clear() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func retryTap() { installTap() }
    @objc func addWordFrom(_ s: NSMenuItem) {
        guard s.tag < history.items.count else { return }
        let h = history.items[s.tag]
        addWordWindow?.close()
        let w = NSWindow(contentViewController: NSHostingController(rootView: AddWordView(transcript: h.raw == h.text ? h.text : h.raw) { [weak self] in
            self?.addWordWindow?.close()
        }))
        w.title = "Add to Dictionary"
        w.isReleasedWhenClosed = false
        w.center()
        addWordWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    @objc func openDictionary() {
        if dictWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Dictate"
            w.styleMask.insert(.resizable)
            w.setContentSize(NSSize(width: 680, height: 500))
            w.isReleasedWhenClosed = false
            w.center()
            dictWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        dictWindow?.makeKeyAndOrderFront(nil)
    }
}

/// Temporary (Task 13 replaces it with the Settings window's Shortcuts page): records one new shortcut.
struct NewShortcutView: View {
    @State var action: Action
    @State private var mode = PressMode.both
    @State private var trigger: Trigger?
    let done: (ShortcutBinding?) -> Void

    var body: some View {
        Form {
            Picker("Action", selection: $action) { ForEach(Action.allCases, id: \.self) { Text($0.title).tag($0) } }
            Picker("Press", selection: $mode) { ForEach(PressMode.allCases, id: \.self) { Text($0.title).tag($0) } }
            LabeledContent("Shortcut") { ShortcutRecorder(trigger: $trigger) }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }
                Button("Add") { if let trigger { done(.init(trigger: trigger, action: action, mode: mode)) } }
                    .disabled(trigger == nil)
            }
        }
        .padding()
        .frame(width: 340)
    }
}

extension Action {
    var title: String {
        switch self {
        case .dictate: return "Dictate"
        case .dictateArabic: return "Dictate in Arabic"
        case .edit: return "Edit selection"
        case .translate: return "Translate"
        case .pasteLast: return "Paste last"
        }
    }
}

extension PressMode {
    var title: String {
        switch self {
        case .tap: return "Tap"
        case .hold: return "Hold"
        case .both: return "Tap or hold"
        }
    }
}
