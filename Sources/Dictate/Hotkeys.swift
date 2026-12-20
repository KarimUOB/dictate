import AppKit
import ApplicationServices
import DictateCore

extension App {
    // MARK: Hotkey

    func installTap() {
        guard tap == nil else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask),
                                        callback: { _, type, event, ctx in
            let app = Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = app.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return app.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else {
            log("event tap failed (accessibility=\(AXIsProcessTrusted()) inputMonitoring=\(CGPreflightListenEventAccess()))")
            return
        }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        log("event tap installed")
    }

    /// Matches the event against the shortcuts in the settings. Returns true to swallow it.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        // Our own Cmd+V and Return: during an fn press they would count as fn used as a modifier.
        if e.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return false }
        // A shortcut is being recorded: it gets every event, and nothing fires.
        if ShortcutCapture.active {
            if !held.isEmpty { forgetPresses() }
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        switch type {
        case .otherMouseDown:
            let t = Trigger.mouse(button: Int(e.getIntegerValueField(.mouseEventButtonNumber)))
            return press(t, binding(t), at: now)
        case .otherMouseUp:
            return release(.mouse(button: Int(e.getIntegerValueField(.mouseEventButtonNumber))), at: now)
        case .flagsChanged:
            guard e.getIntegerValueField(.keyboardEventKeycode) == kFn else { return false }
            if e.flags.contains(.maskSecondaryFn) { _ = press(.fn, binding(.fn), at: now) } else { _ = release(.fn, at: now) }
            return false // never swallow modifier changes, or the fn state gets stuck
        case .keyDown, .keyUp: break
        default: return false
        }
        let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown { presses.otherKeyWhileFnDown() } // fn plus another key is a modifier, not the shortcut
        if code == kEscape, type == .keyDown, !jobs.isEmpty {
            cancelShown(); return true
        }
        // A shortcut key that is down: its repeats and its release are ours, whatever modifiers are left by then.
        if let t = held.keys.first(where: { $0.keyCode == code }) {
            return type == .keyUp ? release(t, at: now) : true
        }
        guard type == .keyDown, e.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return false }
        if code == kSpace, held[.fn] != nil { return press(.fnSpace, binding(.fn), at: now) }
        let t = Trigger.key(code: code, modifiers: Trigger.modifiers(e.flags.rawValue))
        let b = binding(t)
        if b == nil { typedSincePaste = true } // an ordinary key: Undo last dictation no longer knows what ⌘Z would undo
        return press(t, b, at: now)
    }

    func binding(_ t: Trigger) -> ShortcutBinding? { Store.shared.settings.shortcuts.first { $0.trigger == t } }

    /// A shortcut's trigger went down (`b` nil: it isn't one). Returns whether the event is the shortcut's.
    func press(_ t: Trigger, _ b: ShortcutBinding?, at now: TimeInterval) -> Bool {
        guard let b else { return false }
        // Cancel with nothing to cancel: a key goes through to the front app like any other (a mouse button is just ignored).
        if b.action == .cancel, jobs.isEmpty, t.keyCode != nil { typedSincePaste = true; return false }
        // Down while already down (fn or a mouse button; a held key's repeats never get here): its up was
        // missed, e.g. while the tap was disabled. End that press first.
        if held[t] != nil { _ = release(t, at: now) }
        held[t] = b.action
        route(presses.down(t, at: now, mode: b.mode), t, b.action)
        if let delay = PressTracker.holdDelay(t, mode: b.mode) {
            let w = DispatchWorkItem { [weak self] in
                guard let self, !ShortcutCapture.active, let action = self.held[t] else { return }
                self.route(self.presses.holdTimerFired(t, at: ProcessInfo.processInfo.systemUptime), t, action)
            }
            holdTimers[t] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
        }
        return true
    }

    /// A trigger went up. Returns whether it was down as a shortcut.
    func release(_ t: Trigger, at now: TimeInterval) -> Bool {
        holdTimers.removeValue(forKey: t)?.cancel()
        guard let action = held.removeValue(forKey: t) else { return false }
        route(presses.up(t, at: now), t, action)
        return true
    }

    /// Drops every press in progress without firing anything.
    func forgetPresses() {
        holdTimers.values.forEach { $0.cancel() }
        holdTimers = [:]
        held = [:]
        presses = PressTracker()
    }

    /// `tap` toggles; `start` does the same and remembers the press, so its `stop` (push-to-talk released)
    /// finishes the recording it started. Paste last fires on `tap` and `start` only.
    func route(_ events: [PressEvent], _ t: Trigger, _ action: Action) {
        for event in events {
            log("shortcut \(event) (\(action.rawValue))")
            switch event {
            case .tap: perform(action)
            case .start:
                releasedHolds.remove(t)
                perform(action, heldBy: t)
            case .stop:
                releasedHolds.insert(t)
                if let job = jobs.last, job.stage == .recording, job.heldBy == t { finishRecording() }
            }
        }
    }
}

extension Trigger {
    /// Space pressed while fn is down: the fn shortcut, as its own press with fn's action and mode.
    static let fnSpace = Trigger.key(code: kSpace, modifiers: CGEventFlags.maskSecondaryFn.rawValue)
    /// ⌃, ⌥ and ⌘: a key shortcut needs one of them, unless it is an F-key.
    static let commandKeys = CGEventFlags.maskControl.rawValue | CGEventFlags.maskAlternate.rawValue
        | CGEventFlags.maskCommand.rawValue
    /// The modifiers a key shortcut matches on: ⌃⌥⇧⌘. fn is left out, since arrows and F-keys carry it anyway.
    /// The same bits as `NSEvent.ModifierFlags`.
    static func modifiers(_ flags: UInt64) -> UInt64 { flags & (commandKeys | CGEventFlags.maskShift.rawValue) }

    var keyCode: Int? { if case .key(let code, _) = self { return code }; return nil }
}
