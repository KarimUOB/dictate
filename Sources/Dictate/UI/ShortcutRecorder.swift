import AppKit
import DictateCore
import SwiftUI

// MARK: - ShortcutRecorder: click, then press the shortcut

/// A button that records the next shortcut pressed in its window: a key with ⌃, ⌥ or ⌘ (F-keys, Home, End,
/// Page Up/Down, Forward Delete and keypad keys may be alone), fn (fn+Space counts as fn), or a mouse button
/// from 3 up over the window. macOS's own ⌘Q, ⌘W, ⌘Space, ⌘Tab, ⌘H and ⌘M are refused, and so is a typing
/// key alone, with a line under the button saying why; it keeps listening. Esc, a second click, or the
/// window losing focus cancels. While it listens, no shortcut fires.
struct ShortcutRecorder: View {
    @Binding var trigger: Trigger?
    @State private var listening = false
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Button(listening ? "Press a shortcut…" : trigger?.title ?? "Record Shortcut") {
                if listening { ShortcutCapture.end(nil); return }
                refusal = nil
                listening = ShortcutCapture.begin(refused: { refusal = $0 }) { t in
                    listening = false
                    refusal = nil
                    if let t { trigger = t }
                }
            }
            if let refusal { Text(refusal).font(.caption).foregroundStyle(.red) }
        }
        .onDisappear { if listening { ShortcutCapture.end(nil) } }
    }
}

/// The capture in progress: one at a time.
@MainActor enum ShortcutCapture {
    /// True while a recorder listens: the event tap then lets every event through and fires nothing.
    private(set) static var active = false
    private static var monitor: Any?
    private static var resignObserver: Any?
    private static var done: ((Trigger?) -> Void)?
    private static var refused: ((String) -> Void)?
    private static var fnDown = false

    /// Listens in the key window until a shortcut is pressed or the capture is cancelled, then calls `done`
    /// (nil: cancelled). `refused` gets the reason for each key it turns down. Returns false, without
    /// listening, if no window is key.
    static func begin(refused: @escaping (String) -> Void, _ done: @escaping (Trigger?) -> Void) -> Bool {
        end(nil)
        guard let window = NSApp.keyWindow else { Sounds.beep(); return false }
        active = true
        fnDown = false
        self.done = done
        self.refused = refused
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                                queue: .main) { _ in MainActor.assumeIsolated { end(nil) } }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .otherMouseDown, .otherMouseUp]) { e in
            // A click in another of Dictate's windows ends it; keys go to the key window, which `window` stays.
            if e.type == .otherMouseDown && e.window !== window { end(nil); return e }
            return handle(e)
        }
        return true
    }

    /// Stops listening and reports `trigger` (nil: cancelled).
    static func end(_ trigger: Trigger?) {
        guard active else { return }
        active = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        if let o = resignObserver { NotificationCenter.default.removeObserver(o) }
        monitor = nil
        resignObserver = nil
        refused = nil
        let f = done
        done = nil
        f?(trigger)
    }

    /// Turns the key down and keeps listening.
    private static func refuse(_ reason: String) {
        Sounds.beep()
        refused?(reason)
    }

    /// ⌘Q, ⌘W, ⌘Space, ⌘Tab, ⌘H, ⌘M (also with ⇧): quit, close, Spotlight, switch apps, hide, minimise.
    private static func isReserved(code: Int, mods: UInt64) -> Bool {
        guard mods & ~CGEventFlags.maskShift.rawValue == CGEventFlags.maskCommand.rawValue else { return false }
        return code == kSpace || code == kTab || "qwhm".contains { KeyLayout.keyCode(for: $0) == CGKeyCode(code) }
    }

    private static func handle(_ e: NSEvent) -> NSEvent? {
        switch e.type {
        case .otherMouseDown:
            end(.mouse(button: e.buttonNumber))
        case .flagsChanged:
            if Int(e.keyCode) == kFn {
                if e.modifierFlags.contains(.function) { fnDown = true } else if fnDown { end(.fn) }
            }
            return e // modifier changes always pass
        case .keyDown:
            let code = Int(e.keyCode), mods = Trigger.modifiers(UInt64(e.modifierFlags.rawValue))
            if fnDown && code == kSpace {
                end(.fn)
            } else if code == kEscape && mods == 0 {
                end(nil)
            } else if isReserved(code: code, mods: mods) {
                refuse("\(Trigger.key(code: code, modifiers: mods).title) belongs to macOS")
            } else if mods & Trigger.commandKeys != 0 || KeyLayout.bareKeys.contains(code) {
                end(.key(code: code, modifiers: mods))
            } else {
                fnDown = false // fn was a modifier
                refuse("A key by itself can't be a shortcut: you couldn't type it any more. Hold ⌃, ⌥ or ⌘ with it.")
            }
        default:
            break // key-ups and mouse-ups during the capture
        }
        return nil
    }
}

extension Trigger {
    /// For the UI: "fn", "⌃⌥D", "F5", "Mouse 4".
    @MainActor var title: String {
        switch self {
        case .fn: return "fn"
        case .mouse(let button): return "Mouse \(button + 1)"
        case .key(let code, let mods):
            let symbols: [(CGEventFlags, String)] = [(.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
            return symbols.filter { mods & $0.0.rawValue != 0 }.map(\.1).joined() + KeyLayout.name(for: code)
        }
    }
}
