import AppKit
import ApplicationServices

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

    /// Returns true to swallow the event.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        // Our own Cmd+V and Return: during an fn press they would count as fn used as a modifier.
        if e.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return false }
        switch type {
        case .otherMouseDown, .otherMouseUp:
            guard e.getIntegerValueField(.mouseEventButtonNumber) == kMouse4 else { return false }
            if type == .otherMouseDown { keyDown() } else { keyUp() }
            return true
        case .flagsChanged:
            guard e.getIntegerValueField(.keyboardEventKeycode) == kFn else { return false }
            if e.flags.contains(.maskSecondaryFn) { fnPressed() } else { fnReleased() }
            return false // never swallow modifier changes, or the fn state gets stuck
        default: break
        }
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        if code == kEscape, type == .keyDown, !jobs.isEmpty {
            cancelShown(); return true
        }
        // fn+Space = hotkey; any other key while fn is down means fn was a modifier, not the hotkey.
        if code == kSpace, fnDown || spaceFired {
            if e.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
            if type == .keyDown, !spaceFired { cancelFnHold(); spaceFired = true; keyDown() }
            else if type == .keyUp, spaceFired { spaceFired = false; keyUp() }
            return true
        }
        if fnDown, type == .keyDown { cancelFnHold() }
        return false
    }

    // fn alone: tap toggles, hold past fnHoldDelay = push-to-talk (same as the old Karabiner rule).
    func fnPressed() {
        fnDown = true; fnUsed = false; fnFired = false
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.fnDown, !self.fnUsed else { return }
            self.fnFired = true; self.keyDown()
        }
        fnHold = w
        DispatchQueue.main.asyncAfter(deadline: .now() + fnHoldDelay, execute: w)
    }

    func fnReleased() {
        guard fnDown else { return }
        fnDown = false; fnHold?.cancel()
        if fnFired { keyUp() } else if !fnUsed { keyDown(); keyUp() }
    }

    func cancelFnHold() { fnUsed = true; fnHold?.cancel() }

    func keyDown() {
        pressStart = Date()
        pressStartedRecording = false
        if isRecording {
            finishRecording() // one mic: a tap while recording stops it
        } else if jobs.isEmpty || Store.shared.settings.tapWhileProcessing == .newRecording {
            pressStartedRecording = true
            startRecording(arabic: arabicToggleOn)
        } else {
            skipShown()
        }
    }

    func keyUp() {
        defer { pressStart = nil; pressStartedRecording = false }
        guard isRecording, pressStartedRecording, let s = pressStart else { return }
        if Date().timeIntervalSince(s) >= holdThreshold { finishRecording() } // hold = push-to-talk
    }
}
