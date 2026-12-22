import AppKit
import DictateCore
import SwiftUI

extension App {
    // MARK: Icon & panel

    /// The menu-bar icon (MenuBarIcon.swift) shows the newest dictation's stage; while recording its waveform
    /// follows the voice. The panel (MenuPanel.swift) shows the stage too.
    func updateIcon() {
        DispatchQueue.main.async {
            let stage = self.jobs.last?.stage
            let button = self.statusItem.button
            MenuBarIcon.follow(stage == .recording ? self.pill.model.$levels : nil, on: button)
            switch stage {
            case nil: button?.image = MenuBarIcon.image(.outline)
            case .recording: button?.image = MenuBarIcon.image(.solid(levels: nil))
            case .transcribing, .cleaning: button?.image = MenuBarIcon.image(.dots)
            }
            button?.appearsDisabled = false
            self.panel.stage = stage
        }
    }

    /// A mouse-down on the icon. The second one within the system's double-click time of a click that opens
    /// the panel copies the latest dictation instead, whether the panel has opened yet or not; it is
    /// swallowed (nil) so the button doesn't act on it too.
    func iconMouseDown(_ e: NSEvent) -> NSEvent? {
        if e.timestamp - openClickAt < NSEvent.doubleClickInterval {
            openClickAt = 0
            pendingOpen?.cancel(); pendingOpen = nil
            copyLatest()
            return nil
        }
        openClickAt = panel.isShown ? 0 : e.timestamp // a click that closes the panel starts no double-click
        return e
    }

    /// The icon's click: opens the panel, or closes it. A double-click's second click never gets here
    /// (`iconMouseDown` takes it).
    @objc func togglePanel() {
        guard let b = statusItem.button else { return }
        if panel.isShown { pendingOpen?.cancel(); panel.toggle(self, from: b); return } // closing: no wait
        if panel.justClosed && pendingOpen == nil { return } // this click already closed it
        // ponytail: the panel waits 0.15 s, so a fast double-click copies without the panel flashing open;
        // a slower one sees it start to open, then close
        pendingOpen?.cancel()
        let open = DispatchWorkItem { [weak self] in guard let self else { return }; self.pendingOpen = nil; self.panel.toggle(self, from: b) }
        pendingOpen = open
        DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.15), execute: open)
    }

    /// The icon's double-click: copies the latest dictation, with a tick and a sound.
    func copyLatest() {
        panel.close()
        guard let latest = history.items.first else { NSSound.beep(); return }
        Paster.copy(latest.text)
        log("double-click: copied latest")
        Sounds.play("Tink")
        let check = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Copied")
        check?.isTemplate = true
        statusItem.button?.image = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.updateIcon() }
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

    /// Settings at the page it last showed.
    func openSettingsWindow() {
        panel.close(handBack: false)
        openSettings(page: settingsNav.page ?? .general)
    }

    /// A small window for adding a word from `h`'s transcript to the dictionary.
    func addWord(from h: Item) {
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
