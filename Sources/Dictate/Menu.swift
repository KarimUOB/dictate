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

    /// The status line (and the Arabic switch once Arabic is added), the 5 latest dictations, then History…,
    /// "Update to …" when a background check found one, Settings… and Quit. Everything else lives in the Settings window.
    func menuNeedsUpdate(_ menu: NSMenu) {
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
        // A per-dictation switch, like the status: kept here as well as in Settings.
        if s.arabicEnabled {
            let status = arabicEngine.isReady ? "" : arabicEngine.isPreparing ? " (downloading…)" : " (not ready)"
            let a = item("Arabic" + status, #selector(toggleArabic)); a.state = s.arabicActive ? .on : .off
            menu.addItem(a)
        }
        menu.addItem(.separator())
        if history.items.isEmpty {
            menu.addItem(withTitle: "No transcripts yet", action: nil, keyEquivalent: "")
        }
        let df = DateFormatter(); df.dateFormat = "HH:mm"
        for (i, h) in history.items.prefix(5).enumerated() {
            let flat = h.text.replacingOccurrences(of: "\n", with: " ")
            let title = flat.count > 40 ? String(flat.prefix(39)) + "…" : flat
            let mi = item("\(df.string(from: h.date))  \(title)", #selector(copyItem(_:)))
            mi.tag = i; mi.toolTip = h.text
            if h.raw != h.text {
                let sub = NSMenu()
                let cl = item("Copy cleaned", #selector(copyItem(_:))); cl.tag = i
                let rw = item("Copy raw transcript", #selector(copyRaw(_:))); rw.tag = i
                let aw = item("Add word to dictionary…", #selector(addWordFrom(_:))); aw.tag = i
                sub.addItem(cl); sub.addItem(rw); sub.addItem(.separator()); sub.addItem(aw)
                mi.submenu = sub
                menu.addItem(mi)
            } else {
                // Hold Option while the menu is open to turn the row into "Add word…".
                let alt = item("Add word from: \(title)", #selector(addWordFrom(_:)))
                alt.tag = i; alt.isAlternate = true; alt.keyEquivalentModifierMask = .option
                menu.addItem(mi)
                menu.addItem(alt)
            }
        }
        menu.addItem(item("History…", #selector(openHistory)))
        menu.addItem(.separator())
        if let v = Updater.shared.available { menu.addItem(item("Update to \(v)…", #selector(showUpdate))) }
        let settings = item("Settings…", #selector(openSettingsWindow)); settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(item("Quit Dictate", #selector(quit)))
    }

    /// The app's main menu. Never shown (Dictate has no Dock icon or menu bar of its own), but its key
    /// equivalents are what make ⌘Q, ⌘W and ⌘Z ⇧⌘Z ⌘X ⌘C ⌘V ⌘A work in Dictate's windows. Edit actions go to
    /// the first responder (the focused text field); Close to the key window.
    func installMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Dictate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        let main = NSMenu()
        for (title, submenu) in [("Dictate", appMenu), ("Edit", edit), ("Window", window)] {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            top.submenu = submenu
            main.addItem(top)
        }
        NSApp.mainMenu = main
    }

    func item(_ t: String, _ s: Selector) -> NSMenuItem {
        let m = NSMenuItem(title: t, action: s, keyEquivalent: ""); m.target = self; return m
    }

    @objc func openHistory() { openSettings(page: .history) }
    @objc func openSettingsWindow() { openSettings(page: settingsNav.page ?? .general) } // the page it last showed
    @objc func toggleArabic() { Store.shared.settings.arabicActive.toggle() }
    @objc func copyItem(_ s: NSMenuItem) { if s.tag < history.items.count { Paster.copy(history.items[s.tag].text) } }
    @objc func copyRaw(_ s: NSMenuItem) { if s.tag < history.items.count { Paster.copy(history.items[s.tag].raw) } }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func retryTap() { installTap() }
    @objc func showUpdate() { Updater.checkNow() }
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
}
