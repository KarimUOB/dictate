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
                // Never back on without the permission: that freezes input in every app. `Watchdog` takes it out.
                if let t = app.tap, Watchdog.permitted { CGEvent.tapEnable(tap: t, enable: true) }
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
        Watchdog.guardTap(t)
        log("event tap installed")
    }

    /// Tries every 2 s until both permissions are given and the tap is in, so no restart is needed.
    func installTapWhenPermitted() {
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            MainActor.assumeIsolated { // scheduled on the main run loop
                guard let self else { t.invalidate(); return }
                if self.tap == nil, Watchdog.permitted { self.installTap() }
                if self.tap != nil { t.invalidate() }
            }
        }
    }

    /// The watchdog took the tap out: Accessibility or Input Monitoring was turned off while Dictate ran.
    func tapPermissionLost() {
        tap = nil
        forgetPresses()
        if isRecording { cancelShown() } // no shortcut could stop it now
        say("Shortcuts are off: Dictate needs Accessibility and Input Monitoring", seconds: 10, button: "Open Settings") { [weak self] in
            self?.openSettings(page: .permissions)
        }
        installTapWhenPermitted()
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
        // The Space that locked a recording, still down: its repeats would type spaces into the app.
        if code == kSpace, lockSpaceDown {
            if type == .keyUp { lockSpaceDown = false }
            return true
        }
        guard type == .keyDown, e.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return false }
        // Space while a push-to-talk recording is held: keep recording after the release; the next press finishes it.
        if code == kSpace, let i = jobs.indices.last, jobs[i].stage == .recording, let t = jobs[i].heldBy, held[t] != nil {
            jobs[i].heldBy = nil
            jobs[i].locked = true
            lockPress = t
            lockSpaceDown = true
            log("locked")
            pill.show(jobs[i]) // a lock beside the dots: sounds are muted while recording
            return true
        }
        if code == kSpace, held[.fn] != nil { return press(.fnSpace, binding(.fn), at: now) }
        let t = Trigger.key(code: code, modifiers: Trigger.modifiers(e.flags.rawValue))
        let b = binding(t)
        if b == nil { // an ordinary key: Undo last dictation no longer knows what ⌘Z would undo
            let first = !typedSincePaste
            typedSincePaste = true
            if learnable != nil { scheduleCorrectionCheck() }
            if first, code == 36, Trigger.modifiers(e.flags.rawValue) == 0 { countEnterAfterPaste() } // Return
        }
        return press(t, b, at: now)
    }

    /// Typing in the app just pasted into: once it pauses for 2 s, look for a fixed word to offer.
    func scheduleCorrectionCheck() {
        correctionCheck?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.checkCorrection() }
        correctionCheck = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    /// Reads the text around the cursor and, when exactly one word of the last paste was fixed by hand, offers
    /// to remember the fix: a new dictionary word (a name or jargon), or one more mishearing of a word the
    /// dictionary has. Nothing is stored or logged; password fields are never read.
    func checkCorrection() {
        let s = Store.shared.settings
        guard s.learnCorrections, jobs.isEmpty, let l = learnable else { return }
        guard Date().timeIntervalSince(l.at) < 120 else { learnable = nil; return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == l.pid else { return }
        Task { @MainActor in
            guard let nearby = await AXContext.read(pid: l.pid, electron: s.useContext)?.nearby,
                  self.jobs.isEmpty, self.learnable?.at == l.at,
                  let fix = Corrections.find(pasted: l.text, now: nearby) else { return }
            let heard = fix.heard, fixed = fix.fixed, lower = fixed.lowercased()
            let entry = WordDictionary.shared.entries.first { $0.term.lowercased() == lower }
            // Offered three times and never taken: the person doesn't want this one.
            guard self.offered[lower, default: 0] < 3,
                  let offer = Corrections.offer(heard: heard, fixed: fixed, midSentence: fix.midSentence, similar: fix.similar,
                                                aliases: entry?.aliases, unknown: Self.unknownWord) else { return }
            let alias: String? = if case .newWord(let a) = offer { a } else { heard } // what to write when it is heard
            self.learnable = nil
            self.offered[lower, default: 0] += 1
            log("correction offered")
            Sounds.play("Ping", volume: 0.3) // a small ding: the offer is easy to miss, but it is no alarm
            let text = switch offer {
            case .mishearing: "Write “\(fixed)” when Dictate hears “\(heard)”?"
            case .newWord(let a?): "Add “\(fixed)” and write it when Dictate hears “\(a)”?"
            case .newWord(nil): "Add “\(fixed)” to your dictionary?"
            }
            self.say(text, seconds: 12, button: "Add") { [weak self] in
                let words = WordDictionary.shared
                if let i = words.entries.firstIndex(where: { $0.term.lowercased() == lower }) {
                    if let alias { words.entries[i].aliases.append(alias) }
                } else {
                    words.entries.insert(DictEntry(term: fixed, aliases: alias.map { [$0] } ?? []), at: 0)
                }
                log("correction added")
                self?.say("Added “\(fixed)”")
            }
        }
    }

    /// No spell-check language the person uses (the Mac's preferred languages) knows `word`; of a phrase,
    /// any one of its words.
    static func unknownWord(_ word: String) -> Bool {
        let parts = word.split(separator: " ")
        if parts.count > 1 { return parts.contains { unknownWord(String($0)) } }
        let spell = NSSpellChecker.shared
        let mine = Locale.preferredLanguages.compactMap { id -> String? in // "en-AE" -> "en_GB"
            let code = id.replacingOccurrences(of: "-", with: "_"), short = String(code.prefix(2))
            return spell.availableLanguages.first { $0 == code } ?? spell.availableLanguages.first { $0.hasPrefix(short) }
        }
        return (mine.isEmpty ? ["en"] : mine).allSatisfy {
            spell.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location != NSNotFound
        }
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
        let events = presses.up(t, at: now)
        route(events, t, action)
        // A tap under 0.25 s in hold mode gives no event: it still finishes a recording locked on with Space.
        // Not the release of the press that was locked: that one keeps the recording going.
        if t == lockPress {
            lockPress = nil
        } else if events.isEmpty, action == .dictate || action == .dictateArabic, let job = jobs.last, job.stage == .recording, job.locked {
            finishRecording()
        }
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
                if let job = jobs.last, job.stage == .recording, job.heldBy == t {
                    finishRecording()
                    // Held 30 s or more and never locked: Space would have kept it recording hands-free.
                    if let i = jobs.indices.last, jobs[i].id == job.id, (jobs[i].duration ?? 0) >= 30 { jobs[i].hints.insert(.lock) }
                }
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
