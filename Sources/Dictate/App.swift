// Dictate: system-wide dictation for macOS.
// Shortcuts (settings.json, read directly by the event tap; no Karabiner): fn (fn+Space too) and mouse 4 dictate
//   by default; any key combo, F-key, fn or mouse button 3+ can be bound to an action, as tap, hold or both:
//   tap        -> start recording; tap again -> stop, transcribe, clean up, paste (+ Enter)
//   hold       -> record while held; release -> stop, transcribe, clean up, paste (+ Enter)
//   tap while processing -> the newest dictation skips cleanup and pastes raw, or, with "Tap while
//                           processing" set to new recording, another dictation starts
//   Esc while active     -> cancel the newest dictation only
// Overlap: dictations transcribe and clean up side by side, and paste in spoken order, each into the app
//   it was started in.
// Transcription: Parakeet (FluidAudio) by default, or Cohere Transcribe Nano (FluidAudio) or Apple's on-device
//   SpeechAnalyzer as chosen in Settings; Apple's when the chosen one isn't ready.
//   Arabic (optional, "Add Arabic" in Settings → Transcription): Apple's DictationTranscriber or Cohere, never an
//   English engine. Cohere is one download for both.
// Live words (Parakeet dictations): Silero VAD cuts the recording at pauses while it records, and each chunk is
//   transcribed and shown in the pill. Over 30 s the final text is those chunks plus the tail; otherwise the
//   whole recording is transcribed again.
// Pill: a black island at the notch (or under the menu bar / near the bottom), showing the newest dictation;
//   its X cancels it like Esc, and clicking "Cleaning" skips cleanup.
// Cleanup: the user's own `claude` (pre-warmed `claude -p`) or `codex` login; short clean dictations skip it, and
//   if it fails or no CLI is found, the raw transcript is pasted.
//   With "use app context" on, the app's name, selected text and the text around the cursor (read through
//   Accessibility at recording start, never from password fields, capped) go with the transcript; the app's
//   rule sets the style.
// Edit and translate (actions bound to shortcuts): say what to do with the selected text and it
//   is replaced; or speak and the translation is pasted. Both run the chosen CLI once, never press Enter.
// Script hook (optional): the user's script gets each text on stdin before it is pasted (3 s, else unchanged).
// Auto-send (Enter after pasting): decided at recording start from the app rules and web addresses in settings.json.
// Paste: Cmd+V marked so clipboard managers skip it, then the clipboard is put back; typed instead when the
//   focused text field ignores the paste. While recording, the output is muted; quiet speech is boosted
//   before transcription (both settings).
// First launch: a setup window with a live checklist (permissions, fn key, model, cleanup) and a "Try it" box;
//   Settings → About shows it again.

import AVFoundation
import AppKit
import ApplicationServices
import Combine
import DictateCore
import Network
import Security

// MARK: - App

/// One dictation, from recording start until it is pasted or dropped.
struct Job {
    enum Stage { case recording, transcribing, cleaning }
    /// A dictation pastes its text; an edit replaces `selected` as its spoken instruction says; a
    /// translation pastes the speech in the translate-to language.
    enum Kind: Equatable { case dictate, edit(selected: String), translate }
    let id: UUID // also its cleanup's job id
    var target: Target
    var kind = Kind.dictate
    var stage = Stage.recording
    var raw: String? // the transcript as heard, once there is one (History keeps this)
    var spoken: String? // `raw` without a spoken "send it" / "scratch that": what pastes when cleanup is skipped
    var skipCleanup = false
    var arabic: Bool // decided at recording start
    var context: ContextSnapshot? // read off the main thread from recording start; nil until it lands
    var task: Task<Void, Never>? // its transcription and cleanup
    var heldBy: Trigger? // the push-to-talk press that started it: that press's release stops it
    var duration: Double? // the recording's length in seconds, once it has stopped
    var live: LiveWords? // its live words (Parakeet dictations, while VAD is loaded)
    var liveText = ""   // the live words so far, for the pill
    var notice: String? // shown in the pill after its paste (clean-up failed: pasted as spoken)
    var locked = false // a held recording locked on with Space: releasing the shortcut no longer stops it
    var unattended = false // stopped by the silence watch: goes to History only, nobody is there to paste into
    var scratch: SendCommand.Scratch? // started with "scratch that": what is taken back before the paste
    var hints: Set<Nudge> = [] // nudges this dictation qualifies for, shown after its paste (see `nudgeAfterPaste`)
}

@MainActor final class App: NSObject, NSApplicationDelegate {
    let cleaners: [Provider: WarmCLI] = [.claude: WarmCLI(.claude), .codex: WarmCLI(.codex)]
    let recorder = Recorder()
    let history = History()
    let apple = AppleSpeech()
    /// Replaced when the model changes in Settings (`switchEngine`).
    lazy var parakeet = ParakeetEngine(model: Store.shared.settings.parakeetModel) // lazy: Store loads at launch
    var parakeetPrep: Task<Void, Never>? // its setup and retries; choosing Apple or another model cancels them
    var parakeetFailedAt: Date? // its last failed setup attempt
    let arabicEngine = ArabicEngine()
    var arabicPrep: Task<Void, Never>? // its setup and retries; a new setup replaces them
    let cohere = CohereEngine() // dictation's, Arabic's or both
    var coherePrep: Task<Void, Never>? // its setup and retries; once neither uses it, they stop
    var cohereFailedAt: Date? // its last failed setup attempt
    let setup = SetupStatus()
    var statusItem: NSStatusItem!
    let panel = MenuPanel() // the icon's popover
    var tap: CFMachPort? { didSet { panel.hotkeyOn = tap != nil } }
    var settingsWindow: NSWindow?
    var onboardingWindow: NSWindow? // first-launch setup
    let settingsNav = SettingsNavigation()
    var addWordWindow: NSWindow?
    var dictWatch: Any?
    var snipWatch: Any?
    var cleanupWatch: Any?
    var pendingOpen: DispatchWorkItem? // a click's panel, waiting to see if a second click makes it a double-click
    var openClickAt: TimeInterval = 0 // when the click that opens the panel went down (system uptime); 0 = none to pair with
    let network = NWPathMonitor()
    var online: Bool { panel.online }
    var boostWatch: Any?
    var engineWatch: Any?
    var arabicWatch: Any?
    var boostTask: Task<Void, Never>?
    var boostRetry = false // the last boosting update failed: try again at the next dictation

    let pill = Pill()
    /// Dictations in progress, oldest first. Only the newest can be recording (one mic). The pill and
    /// the menu-bar icon show the newest.
    var jobs: [Job] = [] {
        didSet {
            let shown = jobs.last
            guard shown?.id != oldValue.last?.id || shown?.stage != oldValue.last?.stage else { return }
            updateIcon()
            DispatchQueue.main.async { self.pill.show(shown) }
        }
    }
    var waiting: [UUID: Job] = [:] // finished, waiting for an earlier dictation to paste
    var pasteQueue = PasteQueue()
    var pasting: Task<Void, Never>? // the paste in progress: the next one waits for it
    var presses = PressTracker()
    var held: [Trigger: Action] = [:] // shortcuts down now, and the action each press is for
    var holdTimers: [Trigger: DispatchWorkItem] = [:]
    var releasedHolds: Set<Trigger> = [] // push-to-talk releases since each trigger's last start
    var lastPaste: (pid: pid_t, sent: Bool, at: Date)? // the newest dictation's paste, while ⌘Z could still take it back
    var typedSincePaste = false // a key was pressed since (set by the event tap)
    var enterCounts: [String: Int] = [:] // per app: how often Return was the first key after a paste this run
    var silence: SilenceWatch? // the recording in progress's, for "Stop listening after silence"
    var learnable: (pid: pid_t, text: String, at: Date)? // the newest dictation's paste, while a fix of one word in it could be offered
    var correctionCheck: DispatchWorkItem? // the check waiting for typing to pause
    var offered: [String: Int] = [:] // how often each word (lower-cased) was offered to the dictionary this run
    var lockSpaceDown = false // the Space that locked a held recording hasn't come up yet
    var lockPress: Trigger? // the press that was down when a recording was locked, until it is released

    /// Opened again (Spotlight, Finder) while running: there is no Dock icon, so show Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettingsWindow()
        return false
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        if runningFromWrongPlace() { NSApp.terminate(nil); return }
        network.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            DispatchQueue.main.async { self?.panel.online = up }
        }
        network.start(queue: .global(qos: .utility))
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        _ = Store.shared // load settings.json
        AudioMute.onLaunch() // unmute if Dictate died while recording
        pill.current = { [weak self] in self?.jobs.last }
        installMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        // The second click of a double-click is taken here, on its mouse-down: once the panel is open (or
        // opening) the button's own action no longer fires for a click on the icon.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard let self, e.window === self.statusItem.button?.window else { return e }
            return self.iconMouseDown(e)
        }
        DispatchQueue.main.async { self.panel.prepare(self) }
        updateIcon()
        recorder.onLevel = { [weak self] l in
            guard let self else { return }
            self.pill.level(l)
            if self.isRecording, self.silence?.expired(level: l, now: ProcessInfo.processInfo.systemUptime) == true {
                self.stopAfterSilence()
            }
        }
        pill.onCancel = { [weak self] in self?.cancelShown() }
        pill.onSkip = { [weak self] in self?.skipShown() }
        // First launch: the setup window asks for each permission from its own row, not all at once here.
        let firstLaunch = !Store.shared.settings.onboardingDone
        if firstLaunch {
            log("first launch: setup window")
        } else {
            AVCaptureDevice.requestAccess(for: .audio) { ok in log("mic access: \(ok)") }
            if !CGPreflightListenEventAccess() { log("input monitoring not granted; requesting"); CGRequestListenEventAccess() }
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(opts) { log("accessibility not yet granted") }
        }
        // Cleanup works at once with the CLIs in the fixed install folders; once the login shell's PATH is
        // captured (up to 2 s), again with those too. An unchanged config is a no-op, so warm it explicitly.
        refreshCleanup()
        DispatchQueue.global(qos: .utility).async {
            LoginShell.capturePATH()
            DispatchQueue.main.async {
                self.refreshCleanup()
                let s = Store.shared.settings
                if s.cleanupEnabled { self.cleaners[s.provider]?.prewarm() } // a no-op if one is waiting already
            }
        }
        prepareEngines()
        dictWatch = WordDictionary.shared.$entries.dropFirst().debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.refreshCleanup(); self?.refreshBoosting() }
        // receive(on:) so the sink reads the new value: @Published sends it before storing it.
        boostWatch = Store.shared.$settings.map(\.boostVocabulary).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshBoosting() }
        snipWatch = Snippets.shared.$items.dropFirst().debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.refreshCleanup() }
        cleanupWatch = Store.shared.$settings
            .map { ($0.cleanupEnabled, $0.provider, $0.claudeModel, $0.codexModel, $0.claudeEffort, $0.codexEffort) }
            .removeDuplicates { $0 == $1 }.dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshCleanup() }
        // Settings (or an imported settings file) chose another engine or model, or added Arabic or chose its model.
        engineWatch = Store.shared.$settings.map { ($0.engine, $0.parakeetModel) }.removeDuplicates { $0 == $1 }.dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.switchEngine() }
        arabicWatch = Store.shared.$settings.map { ($0.arabicEnabled, $0.arabicModel) }.removeDuplicates { $0 == $1 }.dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.switchArabic() }
        // First launch: no tap attempt before both permissions are given (the timer below installs it then).
        if !firstLaunch || (AXIsProcessTrusted() && CGPreflightListenEventAccess()) { installTap() }
        installTapWhenPermitted()
        Watchdog.start { [weak self] in self?.tapPermissionLost() }
        Updater.start(dictating: { [weak self] in
            self.map { !$0.jobs.isEmpty || !$0.waiting.isEmpty } ?? false
        }, windowOpen: { [weak self] in
            guard let self else { return false }
            return self.panel.isShown || [self.settingsWindow, self.onboardingWindow, self.addWordWindow].contains { $0?.isVisible == true }
        }) // a no-op in builds without the update feed
        Diagnostics.launched(offerReport: { [weak self] url in
            self?.say("Dictate crashed last time · click to report it", seconds: 15) { log("crash report opened"); NSWorkspace.shared.open(url) }
        }, froze: { [weak self] in
            self?.say("Dictate froze and had to restart · click for the report", seconds: 15) {
                NSWorkspace.shared.activateFileViewerSelecting([Watchdog.reportURL])
            }
        })
        if let version = Updater.justUpdated(firstLaunch: firstLaunch) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in // once the menu bar has settled
                Updater.whenSomeoneIsHere {
                    self?.say("Dictate was updated to \(version)", seconds: 12, button: "What's new") { NSWorkspace.shared.open(Updater.notesURL) }
                }
            }
        }
        // Also when a permission is still missing: macOS quits the app after Input Monitoring is granted.
        let missing = !AXIsProcessTrusted() || !CGPreflightListenEventAccess()
            || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
        if firstLaunch || missing { openOnboarding() }
    }

    /// Set before AppKit closes the windows on quit, so the setup window closing then isn't "setup done".
    var terminating = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ n: Notification) { AudioMute.restore(); Diagnostics.quit() }

    /// Launched from a translocated path, Downloads or the Desktop: updates and launch at login break there.
    /// Shows the alert and returns true when the user chose Quit.
    func runningFromWrongPlace() -> Bool {
        guard InstallLocation.isTemporary(bundlePath: Bundle.main.bundlePath, home: NSHomeDirectory()) else { return false }
        log("running from a temporary place")
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Dictate to your Applications folder"
        alert.informativeText = "Drag Dictate into Applications, then open it from there. It can't update itself or start at login from here."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Continue Anyway")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Flow

    /// The Arabic toggle (Settings and the panel): dictations started by `.dictate` are in Arabic while it is on.
    var arabicToggleOn: Bool { let s = Store.shared.settings; return s.arabicEnabled && s.arabicActive }

    /// Whether a dictation started now is in Arabic: the front app's own language if its rule sets one, else the toggle.
    var arabicForFrontApp: Bool {
        let s = Store.shared.settings, id = frontApp?.bundleIdentifier ?? ""
        return s.arabicEnabled && (s.appRules.first { $0.bundleID == id }?.arabic ?? arabicToggleOn)
    }

    /// Arabic's chosen model is ready.
    var arabicReady: Bool { Store.shared.settings.arabicModel == .cohere ? cohere.isReady : arabicEngine.isReady }

    /// `arabic`: the dictation is in Arabic (`arabicToggleOn` for `.dictate`; `.dictateArabic` always).
    /// Arabic that isn't ready beeps at once instead of recording, and its setup starts in the background.
    /// `heldBy`: the push-to-talk press it comes from.
    func startRecording(arabic: Bool, kind: Job.Kind = .dictate, heldBy: Trigger? = nil) {
        let s = Store.shared.settings
        if arabic && !(s.arabicEnabled && arabicReady) { // removed Arabic stays off, even if loaded
            log(s.arabicEnabled ? "arabic not ready" : "arabic not added")
            // One attempt; the launch retries may have ended. Never downloads unless Arabic was added.
            if s.arabicEnabled && s.arabicModel == .cohere {
                if !cohere.isPreparing { prepareCohere(retry: false) }
            } else if s.arabicEnabled && !arabicEngine.isPreparing { prepareArabic(retry: false) }
            Sounds.beep()
            say(downloadNotice(for: .arabic) ?? "Arabic isn't ready yet")
            return
        }
        let id = UUID(), dictation = kind == .dictate
        // The dictation exists from here on, so a quick release or Esc finds it; the start sound says the microphone is on.
        let session = recorder.start(micUID: s.micDeviceUID) { [weak self] error in self?.micOpened(id, error) }
        silence = SilenceWatch(now: ProcessInfo.processInfo.systemUptime, limit: TimeInterval(s.stopAfterSilenceMinutes * 60))
        if dictation && s.cleanupEnabled { cleaners[s.provider]?.prewarm() } // no-op if one is waiting already
        var target = captureTarget()
        if !dictation { target.autoSend = false } // edit and translate never press Enter
        var job = Job(id: id, target: target, kind: kind, arabic: arabic, heldBy: heldBy)
        if dictation && !arabic { job.live = startLiveWords(id, session: session) }
        pasteQueue.enqueue(id)
        jobs.append(job)
        if dictation {
            checkTab(of: job)
            if s.cleanupEnabled && s.useContext { readContext(of: job) }
        }
        retryModelIfStale()
    }

    /// The microphone answered `startRecording`, or failed to. The dictation may be over already.
    private func micOpened(_ id: UUID, _ error: Error?) {
        let i = jobIndex(id), recording = i.map { jobs[$0].stage == .recording } ?? false
        guard let error else {
            guard recording else { return }
            let sound = Sounds.play("Tink")
            if Store.shared.settings.muteWhileRecording { AudioMute.muteIfNeeded(after: sound) } // after the sound is heard
            return
        }
        log("record start failed: \(errorKind(error))")
        if recording {
            _ = recorder.stop()
            settle(id, nil)
        }
        guard !isRecording else { return } // a newer dictation is on: its own answer counts
        Sounds.beep()
        if micDenied { sayMicDenied() } else { say("The microphone didn't start. Try again", seconds: 5) }
    }

    /// Live words for a dictation Parakeet will transcribe (the chosen engine, and ready), or nil. Without
    /// VAD yet there are none: it loads in the background for the next dictation, never waited for.
    func startLiveWords(_ id: UUID, session: Int) -> LiveWords? {
        let s = Store.shared.settings
        guard s.engine == .parakeet, parakeet.isReady else { return nil }
        guard let vad = parakeet.vad else {
            Task { [parakeet] in await parakeet.loadVAD() }
            return nil
        }
        let live = LiveWords(recorder: recorder, session: session, engine: parakeet, vad: vad, boost: s.boostQuietSpeech) {
            [weak self] text in self?.liveText(text, for: id)
        }
        Task { await live.start() }
        return live
    }

    /// A dictation's live words so far: kept with it, and shown while it is the newest.
    func liveText(_ text: String, for id: UUID) {
        guard let i = jobIndex(id) else { return }
        jobs[i].liveText = text
        if i == jobs.count - 1 { pill.setLiveText(text) }
    }

    /// Reads what the dictation's app shows, off the main thread, for its cleanup. Cleanup never waits for
    /// it: a dictation whose read hasn't landed by then is cleaned without it. Logs lengths only.
    func readContext(of job: Job) {
        let id = job.id, pid = job.target.pid
        Task { @MainActor in
            let t0 = Date()
            let context = await AXContext.read(pid: pid)
            let n = (context?.selected?.count ?? 0) + (context?.nearby?.count ?? 0)
            log(String(format: "context %d (%.2fs)", n, Date().timeIntervalSince(t0)))
            if let i = self.jobIndex(id) { self.jobs[i].context = context }
        }
    }

    var isRecording: Bool { jobs.last?.stage == .recording }

    func jobIndex(_ id: UUID) -> Int? { jobs.firstIndex { $0.id == id } }

    /// Esc and the pill's X: cancel the newest dictation only. Earlier ones carry on.
    func cancelShown() {
        guard let job = jobs.last else { return }
        log("cancelled")
        if job.stage == .recording { _ = recorder.stop(); AudioMute.restore() }
        settle(job.id, nil)
        job.task?.cancel()
        cleaners.values.forEach { $0.cancel(jobID: job.id) } // a no-op unless it is cleaning
        APIRunner.cancel(jobID: job.id)
        Sounds.play("Funk")
    }

    /// A tap while processing (by default) and a click on the pill's "Cleaning": the newest dictation
    /// skips cleanup and pastes raw.
    func skipShown() {
        guard let i = jobs.indices.last else { return }
        switch jobs[i].stage {
        case .recording: break
        case .transcribing: jobs[i].skipCleanup = true // skip cleanup once the transcript lands
        case .cleaning:
            if case .edit = jobs[i].kind { return } // nothing raw to paste over the selection: Esc cancels an edit
            let id = jobs[i].id, task = jobs[i].task
            if let raw = jobs[i].spoken ?? jobs[i].raw { settle(id, expanded(raw), raw: true) }
            cleaners.values.forEach { $0.cancel(jobID: id) }
            APIRunner.cancel(jobID: id)
            task?.cancel() // stops a translation's CLI
        }
    }

    /// A recording left running with no voice for the chosen time: stops it like a tap would. What was said
    /// goes to History only (`unattended`), since nobody is there to paste into.
    func stopAfterSilence() {
        guard isRecording, let i = jobs.indices.last else { return }
        let minutes = Store.shared.settings.stopAfterSilenceMinutes
        silence = nil
        jobs[i].unattended = true
        log("stopped after \(minutes) min of silence")
        finishRecording() // its message comes with its History entry (see `settle`): the pill shows the job until then
    }

    func finishRecording() {
        guard let i = jobs.indices.last, jobs[i].stage == .recording else { return }
        let samples = recorder.stop()
        AudioMute.restore() // before the sound, so it is heard
        Sounds.play("Pop")
        let job = jobs[i]
        if let live = job.live { Task { await live.stop() } } // no more chunks; `finish` uses the ones cut
        guard Double(samples.count) > 16000 * PressTracker.minRecording else { log("too short, ignored"); settle(job.id, nil); return }
        // Exact zeros: the mic is off (a closed MacBook lid keeps its mic listed but silent). Say so in the panel.
        panel.micSilent = !samples.contains { $0 != 0 }
        if panel.micSilent { // a denied microphone also gives exact zeros: say which it is
            log(micDenied ? "mic permission not granted" : "mic gave pure silence")
            Sounds.beep()
            settle(job.id, nil)
            if micDenied { sayMicDenied() } else { say("No sound from the microphone") }
            return
        }
        let s = Store.shared.settings
        if UserDefaults.standard.bool(forKey: "keepRecordings") { saveRecordingForAB(samples, arabic: job.arabic) } // as recorded, not boosted
        let audio = s.boostQuietSpeech ? AudioMath.normalize(samples) : samples
        let (engine, transcriber) = pickEngine(arabic: job.arabic)
        if boostRetry { refreshBoosting() }
        jobs[i].stage = .transcribing
        jobs[i].duration = Double(samples.count) / 16000
        jobs[i].task = Task { @MainActor in await self.process(job.id, audio, engine, transcriber, live: job.live) }
        DispatchQueue.main.asyncAfter(deadline: .now() + transcribeDeadline(audioSeconds: Double(samples.count) / 16000)) {
            guard let i = self.jobIndex(job.id), self.jobs[i].stage == .transcribing else { return }
            log("transcribe timeout")
            Sounds.beep()
            self.jobs[i].task?.cancel()
            self.settle(job.id, nil) // a late transcript finds the job gone and is ignored
            self.say("Couldn't transcribe that")
        }
    }

    /// Transcribes and cleans up one dictation, then settles it. Stops quietly once it is cancelled.
    /// `audio`: the recording as it is transcribed (boosted when that setting is on).
    @MainActor private func process(_ id: UUID, _ audio: [Float], _ engine: EngineChoice,
                                    _ transcriber: Transcriber, live: LiveWords?) async {
        var used = engine
        var raw: String
        do {
            do {
                raw = try await transcribeFinal(audio, engine, transcriber, live: live)
            } catch where (engine == .base(.parakeet) || engine == .base(.cohere)) && jobIndex(id) != nil && apple.isReady {
                // Parakeet or Cohere was ready but failed on this recording: try it once with Apple.
                log("transcribe failed (\(engine.name)): \(errorKind(error))")
                log("fallback apple")
                used = .base(.apple)
                raw = try await transcribe(audio, used, apple)
            }
        } catch {
            guard jobIndex(id) != nil else { return } // cancelled
            log("transcribe failed (\(used.name)): \(errorKind(error))")
            Sounds.beep()
            settle(id, nil)
            say(downloadNotice(for: used) ?? "Couldn't transcribe that")
            return
        }
        guard let i = jobIndex(id) else { return } // cancelled
        jobs[i].raw = raw
        guard !raw.isEmpty else { settle(id, nil); say("Didn't catch that"); return }
        // Ending in "send it": the words aren't pasted, and Enter follows the paste. `jobs[i].raw` stays as heard.
        if jobs[i].kind == .dictate, Store.shared.settings.sendBySaying, jobs[i].target.pid != getpid(),
           let rest = SendCommand.strip(raw) {
            log("send command")
            jobs[i].target.autoSend = true
            jobs[i].target.autoSendFromURL = false // asked for: no tab check
            raw = rest
        }
        // Starting with "scratch that": what is before the cursor is taken back, then what follows pastes in its place.
        if jobs[i].kind == .dictate, Store.shared.settings.scratchBySaying, let (scratch, rest) = SendCommand.stripScratch(raw) {
            log("scratch command")
            jobs[i].scratch = scratch
            raw = rest
        }
        jobs[i].spoken = raw
        // Only a command was said: it acts in its place in spoken order, once the dictations before it have pasted.
        if raw.isEmpty { settle(id, ""); return }
        let s = Store.shared.settings
        switch jobs[i].kind {
        case .dictate:
            if !s.cleanupEnabled, Nudges.hasFillers(raw) { jobs[i].hints.insert(.cleanup) }
            if jobs[i].context?.selected?.isEmpty == false { jobs[i].hints.insert(.editByVoice) }
        case .edit(let selected):
            jobs[i].stage = .cleaning
            switch await runOnce(id, .edit, Prompts.edit, editMessage(selected: selected, instruction: raw)) {
            case .success(let edited): settle(id, withEdges(of: selected, edited))
            case .failure(let error):
                guard jobIndex(id) != nil else { return } // cancelled or skipped meanwhile
                Sounds.beep() // the selection stays as it was: the instruction is never pasted over it
                settle(id, nil)
                say(AIReason.notice("Couldn't edit that", aiReason(error)))
            }
            return
        case .translate:
            if jobs[i].skipCleanup { settle(id, expanded(raw), raw: true); return }
            jobs[i].stage = .cleaning
            let message = userMessage(CleanupInput(transcript: raw, style: .standard, context: nil))
            switch await runOnce(id, .translate, Prompts.translate(Store.shared.settings.translateLanguage), message) {
            case .success(let translated): settle(id, translated)
            case .failure(let error): // the speech as it was said
                if let i = jobIndex(id) { jobs[i].notice = AIReason.notice("Couldn't translate that", aiReason(error)) }
                settle(id, expanded(raw), raw: true)
            }
            return
        }
        if let snip = Snippets.shared.exactMatch(raw) { settle(id, snip); return }
        // Cleanup off or skipped, or the provider not ready: the transcript as it is. Short clean dictations skip the AI.
        guard s.cleanupEnabled, !jobs[i].skipCleanup, s.providerProblem == nil else {
            settle(id, expanded(raw)); return
        }
        raw = Fillers.strip(raw) // from here on, whatever pastes: cleaned, or as spoken when the AI fails
        if s.skipCleanupOffline && !online { log("offline, cleanup skipped"); settle(id, expanded(raw)); return }
        if s.skipShortDictations && CleanupPolicy.shouldSkip(raw, style: jobs[i].target.style) {
            settle(id, expanded(CleanupPolicy.quickFormat(raw))); return
        }
        jobs[i].stage = .cleaning
        let started = Date()
        do {
            let context = s.useContext ? jobs[i].context : nil // nil if its read hasn't landed: no waiting
            let answer = try await runAI(s.provider, system: cleanupPrompt(),
                                         message: userMessage(CleanupInput(transcript: raw, style: jobs[i].target.style, context: context)),
                                         jobID: id)
            let cleaned = Fillers.withoutCommentary(answer, raw: raw) ?? raw
            if cleaned != answer { log("cleanup: the AI's own comment left out") }
            log(String(format: "cleanup (%@) %.2fs, %d -> %d chars", s.provider.rawValue,
                       Date().timeIntervalSince(started), raw.count, cleaned.count))
            settle(id, expanded(cleaned)) // ignored if a skip got there first
        } catch {
            guard jobIndex(id) != nil else { return } // skipped or cancelled: settled already, not a failure
            log(String(format: "cleanup (%@) failed: %@ after %.1fs", s.provider.rawValue,
                       WarmCLI.kind(error), Date().timeIntervalSince(started)))
            if (error as? WarmCLI.Failure) != .cancelled {
                jobs[jobIndex(id)!].notice = AIReason.notice("Clean-up failed", aiReason(error), tail: ": pasted as spoken")
            }
            settle(id, expanded(raw), raw: true)
        }
    }

    /// One message through `p`, whatever it is: claude's waiting process (when a `jobID` is given and the
    /// idle one was configured with `system`), a one-off CLI process, or the API. Throws `WarmCLI.Failure`s.
    func runAI(_ p: Provider, system: String, message: String, jobID: UUID? = nil) async throws -> String {
        let s = Store.shared.settings
        if p == .api { return try await APIRunner.run(APIRunner.config(s), system: system, message: message, effort: s.claudeEffort, jobID: jobID) }
        if let jobID, let cli = cleaners[p] { return try await cli.run(message, jobID: jobID) }
        return try await WarmCLI.runCold(p, cliConfig(p, systemPrompt: system), message: message)
    }

    /// One edit or translate run of the chosen provider, whether or not cleanup is on. A failure is
    /// logged (unless the dictation was cancelled or skipped meanwhile, when the caller sees `jobIndex` nil).
    @MainActor private func runOnce(_ id: UUID, _ action: Action, _ system: String, _ message: String) async -> Result<String, Error> {
        let p = Store.shared.settings.provider, started = Date()
        do {
            let text = try await runAI(p, system: system, message: message)
            log(String(format: "%@ (%@) %.2fs, %d chars", action.rawValue, p.rawValue, Date().timeIntervalSince(started), text.count))
            return .success(text)
        } catch {
            if jobIndex(id) != nil {
                log(String(format: "%@ (%@) failed: %@ after %.1fs", action.rawValue, p.rawValue,
                           WarmCLI.kind(error), Date().timeIntervalSince(started)))
            }
            return .failure(error)
        }
    }

    /// Dictionary aliases, then snippets.
    func expanded(_ text: String) -> String { Snippets.shared.expand(WordDictionary.shared.applyAliases(text)) }

    /// The dictation is done: `text` pastes in its place in spoken order (`raw`: cleanup failed or was
    /// skipped), or nil drops it. Pastes whatever this unblocks. The first call per dictation wins.
    func settle(_ id: UUID, _ text: String?, raw: Bool = false) {
        guard let i = jobIndex(id) else { return }
        let job = jobs.remove(at: i)
        if let live = job.live { Task { await live.stop() } }
        let ready: [(UUID, String)]
        if let text {
            waiting[id] = job
            ready = raw ? pasteQueue.fail(id, raw: text) : pasteQueue.complete(id, text: text)
        } else {
            ready = pasteQueue.cancel(id)
        }
        let hook = Store.shared.settings.scriptHookPath ?? ""
        for (id, text) in ready {
            guard let job = waiting.removeValue(forKey: id) else { continue }
            // The script hook starts now, alongside earlier pastes; the pastes stay in spoken order.
            let hooked = Task { () async -> String in
                guard !hook.isEmpty, !text.isEmpty else { return text }
                return await ScriptHook.run(hook, text)
            }
            let previous = pasting
            pasting = Task { @MainActor in
                let text = await hooked.value
                await previous?.value
                if text.isEmpty { // only "send it" and/or "scratch that" was said: nothing to add, paste or nudge about
                    guard !job.unattended else { return }
                    if let scratch = job.scratch, let why = await self.takeBack(scratch, in: job.target, replacing: false) {
                        Sounds.beep(); self.say(why)
                    }
                    if await self.pressEnterAfterPaste(job.target) { // only into the app that was dictated into
                        log("press enter")
                        Paster.key(36) // Return
                        self.lastPaste?.sent = true // ⌘Z can't take back what was sent
                        self.learnable = nil
                    }
                    return
                }
                self.history.add(Item(text: text, raw: job.raw ?? text, date: Date(), kind: job.kind.historyKind,
                                      duration: job.duration))
                guard !job.unattended else { // nobody is there, and pasting would pull its app to the front
                    let minutes = Store.shared.settings.stopAfterSilenceMinutes
                    self.say("Stopped listening after \(minutes) minute\(minutes == 1 ? "" : "s") of silence · what you said is in History", seconds: 8)
                    return
                }
                var notice = job.notice
                if let scratch = job.scratch, let why = await self.takeBack(scratch, in: job.target, replacing: true) {
                    notice = "Couldn't replace the last one: \(why)" // the new text still pastes
                }
                let spacing: Bool = { if case .edit = job.kind { return false }; return true }()
                let pasted = await self.paste(text, into: job.target, spacing: spacing)
                if job.kind != .dictate || job.arabic { self.learnable = nil } // translations and Arabic are never learned from
                if pasted {
                    if let notice { self.say(notice) } else { self.nudgeAfterPaste(job, text: text) }
                }
            }
        }
    }

    // MARK: Actions

    /// What a shortcut press does. `heldBy`: the push-to-talk press it comes from (see `route`).
    func perform(_ action: Action, heldBy: Trigger? = nil) {
        switch action {
        case .pasteLast: pasteLast()
        case .undoLast: undoLast()
        case .copyLast: copyLatest()
        case .cancel: if !jobs.isEmpty { cancelShown() }
        case .pressEnter: pressEnter()
        case .edit, .translate: startAIAction(action, heldBy: heldBy)
        case .dictate, .dictateArabic:
            if isRecording {
                finishRecording() // one mic: a press while recording stops it
            } else if jobs.isEmpty || Store.shared.settings.tapWhileProcessing == .newRecording {
                startRecording(arabic: action == .dictateArabic || arabicForFrontApp, heldBy: heldBy)
            } else {
                skipShown()
                nudgeSoon(.newRecording, "No need to wait: Dictate can start your next dictation while the last one is cleaned.", button: "Turn on") { [weak self] in
                    Store.shared.settings.tapWhileProcessing = .newRecording
                    self?.say("On: a tap now starts the next dictation")
                }
            }
        }
    }

    /// Edit and translate: a press starts recording (the instruction, or the speech to translate); a press
    /// while recording stops it, as the dictation shortcut does. They need the chosen provider's CLI, and
    /// an edit needs selected text, read before anything can move the focus. Without them: a beep.
    func startAIAction(_ action: Action, heldBy: Trigger? = nil) {
        if isRecording { finishRecording(); return }
        let provider = Store.shared.settings.provider
        guard Store.shared.settings.providerProblem == nil else {
            log("\(action.rawValue): \(provider.rawValue) not ready")
            Sounds.beep()
            say("Set up AI in Settings first") { [weak self] in self?.openSettings(page: .cleanup) }
            return
        }
        guard action == .edit else { startRecording(arabic: arabicForFrontApp, kind: .translate, heldBy: heldBy); return }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        Task { @MainActor in
            guard let selected = await AXContext.selectedText(pid: pid) else {
                log("edit: no selected text")
                Sounds.beep()
                self.say("Select some text first")
                return
            }
            // The edit replaces the selection in the app it came from: that app must still be in front.
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                log("edit: front app changed")
                Sounds.beep()
                self.say("Couldn't edit that")
                return
            }
            if let t = heldBy, self.releasedHolds.contains(t) { log("edit: released before recording"); return }
            guard !self.isRecording else { Sounds.beep(); return } // another shortcut started recording meanwhile
            log("edit: \(selected.count) chars selected")
            self.startRecording(arabic: self.arabicForFrontApp, kind: .edit(selected: selected), heldBy: heldBy)
        }
    }

    /// The latest dictation, pasted again into the frontmost app (no Enter), after any paste in progress
    /// (so the one that paste adds to the history counts).
    func pasteLast() {
        let previous = pasting
        pasting = Task { @MainActor in
            await previous?.value
            guard let text = self.history.items.first?.text else { Sounds.beep(); self.say("Nothing to paste yet"); return }
            await self.closePanelBeforePaste()
            self.noticeIfCopied(await Paster.paste(text, enter: false, typingFallback: Store.shared.settings.typingFallback))
        }
    }

    /// Sends what was dictated without the keyboard. A dictation in progress (recording, transcribing or
    /// cleaning) gets Enter after its paste, and a recording is stopped; with none, Return goes to the front app now.
    func pressEnter() {
        if let i = jobs.indices.last {
            if case .edit = jobs[i].kind { Sounds.beep(); return } // an edit replaces a selection: nothing to send
            guard jobs[i].target.pid != getpid() else { return } // never Enter into Dictate's own windows
            jobs[i].target.autoSend = true
            jobs[i].target.autoSendFromURL = false // asked for: no tab check
            log("press enter (after paste)")
            if jobs[i].stage == .recording { finishRecording() }
        } else {
            // After any paste still on its way, so Return can't land before the text it sends.
            let previous = pasting
            pasting = Task { @MainActor in
                await previous?.value
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() else { return }
                log("press enter")
                Paster.key(36) // Return
                self.lastPaste?.sent = true // so Undo last refuses ("Already sent") instead of firing ⌘Z into the app
                self.learnable = nil
            }
        }
    }

    /// Why the newest dictation can't be taken back with ⌘Z, or nil when it can: it was pasted (not typed, not
    /// sent with Enter), its app is in front and no key was pressed since.
    func cannotUndoLast() -> String? {
        guard let last = lastPaste else { return "Nothing to undo" }
        guard !last.sent else { return "Already sent: it can't be undone" }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == last.pid else { return "Go back to the app you dictated into" }
        guard !typedSincePaste else { return "You've typed since: use ⌘Z" }
        guard KeyLayout.keyCode(for: "z") != nil else { return "Couldn't undo that" } // never a fixed code: ⌘W closes the window
        return nil
    }

    private func pressUndo() {
        if let z = KeyLayout.keyCode(for: "z") { Paster.key(z, flags: .maskCommand) }
        lastPaste = nil
    }

    /// A spoken "scratch that", before its paste (`replacing`) or on its own. `.everything` is all the text before the
    /// cursor: ⌃U in a terminal, elsewhere it is selected, and the paste (or Delete) replaces the selection, so one ⌘Z
    /// brings it back. Where the text can't be read, and for `.last`, ⌘Z takes back the last dictation. The reason
    /// when nothing could be taken back.
    private func takeBack(_ scratch: SendCommand.Scratch, in t: Target, replacing: Bool) async -> String? {
        if scratch == .everything {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == t.pid else { return "Go back to the app you dictated into" }
            if terminals.contains(t.bundleID), let u = KeyLayout.keyCode(for: "u") {
                Paster.key(u, flags: .maskControl)
                lastPaste = nil
                log("scratch: terminal line cleared")
                try? await Task.sleep(for: .milliseconds(200)) // the app applies it before the text or Return lands
                return nil
            }
            if await selectToStart(t.pid) {
                if !replacing { Paster.key(51); try? await Task.sleep(for: .milliseconds(200)) } // Delete
                lastPaste = nil
                log("scratch: text before the cursor removed")
                return nil
            }
        }
        if let why = cannotUndoLast() { return why }
        pressUndo()
        log("scratch: last dictation removed")
        try? await Task.sleep(for: .milliseconds(200)) // the app applies the undo before spacing is read and the text lands
        return nil
    }

    /// Selects from the cursor to the start of the text with ⇧⌘↑. False when nothing before the cursor could be read
    /// or the selection didn't grow. Only in an editable field: in a list the keys would select its rows.
    private func selectToStart(_ pid: pid_t) async -> Bool {
        let electron = Store.shared.settings.useContext
        guard let before = await AXContext.editableSelection(pid: pid, electron: electron), before.location > 0 else { return false }
        Paster.key(126, flags: [.maskCommand, .maskShift])
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(50))
            if let now = await AXContext.editableSelection(pid: pid, electron: electron), now.length > before.length { return true }
        }
        return false
    }

    /// Takes back the newest dictation with ⌘Z when `cannotUndoLast` allows. Otherwise a beep and the reason.
    func undoLast() {
        if let why = cannotUndoLast() { Sounds.beep(); say(why); return }
        pressUndo()
        log("undo last")
    }

    /// Gives each cleanup CLI its config: the current settings, dictionary and snippets for the chosen
    /// provider while cleanup is on (its idle process restarts if that changed), nothing for the other (it stops).
    func refreshCleanup() {
        let s = Store.shared.settings
        let prompt = cleanupPrompt()
        for (p, cli) in cleaners {
            guard s.cleanupEnabled, p == s.provider else { cli.refresh(nil); continue }
            cli.refresh(cliConfig(p, systemPrompt: prompt))
        }
    }

    /// The cleanup system prompt, with the dictionary's and the snippets' hints.
    func cleanupPrompt() -> String {
        Prompts.cleanupSystem(hints: WordDictionary.shared.promptHint() + Snippets.shared.promptHint())
    }

    /// History's Re-clean: cleans `raw` again with the chosen provider's CLI (whether or not cleanup is on),
    /// runs the script hook on it like any paste, adds it to the history (so Paste last uses it), then pastes
    /// it like Paste again. False when the cleanup failed (logged, kind only).
    func reclean(_ raw: String) async -> Bool {
        let s = Store.shared.settings, p = s.provider, started = Date()
        let message = userMessage(CleanupInput(transcript: Fillers.strip(raw), style: .standard, context: nil))
        do {
            let answer = try await runAI(p, system: cleanupPrompt(), message: message)
            let cleaned = Fillers.withoutCommentary(answer, raw: raw) ?? Fillers.strip(raw)
            log(String(format: "reclean (%@) %.2fs, %d -> %d chars", p.rawValue, Date().timeIntervalSince(started), raw.count, cleaned.count))
            let hook = s.scriptHookPath ?? ""
            let text = hook.isEmpty ? expanded(cleaned) : await ScriptHook.run(hook, expanded(cleaned))
            history.add(Item(text: text, raw: raw, date: Date(), kind: .reclean))
            pasteFromSettings(text)
            return true
        } catch {
            log(String(format: "reclean (%@) failed: %@ after %.1fs", p.rawValue, WarmCLI.kind(error), Date().timeIntervalSince(started)))
            return false
        }
    }

    /// History's Paste again and Re-clean: hides Dictate so the app that was in front comes back, then pastes
    /// there (no Enter), after any paste in progress.
    func pasteFromSettings(_ text: String) {
        NSApp.hide(nil)
        let previous = pasting
        pasting = Task { @MainActor in
            await previous?.value
            let me = ProcessInfo.processInfo.processIdentifier
            for _ in 0..<10 where NSWorkspace.shared.frontmostApplication?.processIdentifier == me {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier != me else {
                log("paste from history: no other app in front")
                Sounds.beep()
                self.noticeCopied(openAccessibility: false)
                Paster.copy(text)
                return
            }
            self.noticeIfCopied(await Paster.paste(text, enter: false, typingFallback: Store.shared.settings.typingFallback))
        }
    }

    /// One tiny cleanup with `p`, for the Test buttons: what happened, in plain words.
    func testProvider(_ p: Provider) async -> String {
        do {
            _ = try await runAI(p, system: cleanupPrompt(), message: userMessage(CleanupInput(transcript: "um so this is a test", style: .standard, context: nil)))
            return "Works ✓"
        } catch {
            log("test (\(p.rawValue)) failed: \(WarmCLI.kind(error))")
            if let reason = aiReason(error, provider: p) { return reason.testWords }
            return "Failed (\((error as? WarmCLI.Failure)?.kind ?? errorKind(error)))"
        }
    }

    /// Why `error` (from `runAI` through `provider`) happened, in plain words, or nil when none fits.
    func aiReason(_ error: Error, provider: Provider? = nil) -> AIReason? {
        let provider = provider ?? Store.shared.settings.provider
        let tool = provider == .claude ? "Claude Code" : "Codex"
        switch error as? WarmCLI.Failure {
        case .httpStatus(let code): return .http(code)
        case .unreachable: return .unreachable(local: [.ollama, .lmstudio].contains(Store.shared.settings.apiService))
        case .timedOut: return .timedOut
        case .insecure: return .needsHTTPS
        case .notInstalled: return .notInstalled(tool: tool)
        case .cliError(let detail): return .cli(detail, tool: tool)
        default: return nil
        }
    }

    /// The provider's model and effort from the settings, with `systemPrompt`.
    func cliConfig(_ p: Provider, systemPrompt: String) -> WarmCLI.Config {
        let s = Store.shared.settings
        let (model, effort) = p == .claude ? (s.claudeModel, s.claudeEffort) : (s.codexModel, s.codexEffort)
        return .init(model: ModelCatalog.resolve(p, model), effort: effort, systemPrompt: systemPrompt)
    }

    // MARK: Engines

    /// Sets up Apple's transcriber (the fallback), Parakeet when it is the chosen engine, Arabic's model once
    /// added, and Cohere while dictation or Arabic uses it.
    func prepareEngines() {
        prepareWithRetry("apple") { [apple] in try await apple.prepare() }
        let s = Store.shared.settings
        if s.engine == .parakeet && !awaitingApproval { prepareParakeet() }
        if s.arabicEnabled && s.arabicModel == .apple { prepareArabic() }
        updateCohere()
    }

    /// A fresh install's dictation model isn't downloaded until the setup window's Download button (or
    /// Settings') approves it: true while that is pending. Never for Apple's, a model already on disk,
    /// or an existing install (`modelApproved` is true in every file written before it existed).
    var awaitingApproval: Bool {
        let s = Store.shared.settings
        guard !s.modelApproved else { return false }
        switch s.dictationModel {
        case .apple: return false
        case .parakeet(let id): return !(ParakeetEngine.folder(id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        case .cohere: return !FileManager.default.fileExists(atPath: CohereEngine.folder.path)
        }
    }

    /// The Download buttons and Retry: approves the chosen dictation model and sets it up.
    func downloadDictationModel() {
        Store.shared.settings.modelApproved = true
        prepareDictationModel()
    }

    /// The engine or Parakeet model changed: a new model gets a new engine (the old one's setup stops), and
    /// Parakeet, when chosen, is set up, then boosts the dictionary. Choosing another engine stops Parakeet's
    /// setup (choosing Parakeet again starts it again). Apple is always set up at launch.
    func switchEngine() {
        let s = Store.shared.settings
        if s.parakeetModel != parakeet.model {
            stopParakeetSetup()
            parakeet = ParakeetEngine(model: s.parakeetModel)
        }
        if s.engine == .parakeet && !awaitingApproval { prepareParakeet() } else { stopParakeetSetup() }
        updateCohere()
    }

    /// Arabic was added or removed, or given another model: that model is set up, the other's setup stops.
    func switchArabic() {
        let s = Store.shared.settings
        if s.arabicEnabled && s.arabicModel == .apple { prepareArabic() } else { arabicPrep?.cancel() }
        updateCohere()
    }

    /// Settings' and the setup window's Retry: sets up the chosen dictation model.
    func prepareDictationModel() {
        if Store.shared.settings.engine == .cohere { prepareCohere() } else { prepareParakeet() }
    }

    /// Stops Parakeet's setup in progress and its retries.
    private func stopParakeetSetup() {
        parakeetPrep?.cancel()
        parakeetPrep = nil
        parakeet.cancelPrepare()
        setup.parakeet = .idle
    }

    /// Sets up the current Parakeet model (downloading it the first time), with its progress in Settings,
    /// then gives it the dictionary to boost. Also Settings' Retry: it replaces any pending retry.
    /// `retry`: false = one attempt.
    func prepareParakeet(retry: Bool = true) {
        parakeetPrep?.cancel()
        let engine = parakeet, model = parakeet.model
        guard !engine.isReady else { setup.parakeet = .ready; refreshBoosting(); return }
        setup.parakeet = .preparing(nil)
        parakeetPrep = prepareWithRetry("parakeet (\(model))", retry: retry, { [weak self] in
            try await engine.prepare { @Sendable p in // called off the main thread
                Task { @MainActor in if self?.parakeet.model == model { self?.setup.progress(\.parakeet, p) } }
            }
        }, starting: { self.setup.parakeet = .preparing(nil) },
           then: { self.setup.parakeet = .ready; self.refreshBoosting(); Task { await engine.loadVAD() } },
           failed: { self.setup.parakeet = .failed; self.parakeetFailedAt = Date() })
    }

    /// At a dictation's start: the chosen engine is Parakeet or Cohere but isn't ready, nothing is setting it up,
    /// and its last attempt failed over 10 minutes ago (the launch retries have ended): one more attempt, in the
    /// background.
    func retryModelIfStale() {
        let engine = Store.shared.settings.engine
        let (ready, failedAt) = engine == .cohere ? (cohere.isReady, cohereFailedAt) : (parakeet.isReady, parakeetFailedAt)
        guard engine != .apple, !ready, setup.phase(engine) == .failed,
              let failed = failedAt, Date().timeIntervalSince(failed) > 600 else { return }
        log("\(engine.rawValue): trying again")
        if engine == .cohere { prepareCohere(retry: false) } else { prepareParakeet(retry: false) }
    }

    /// Sets Cohere up while dictation or Arabic uses it (a setup in progress carries on); once neither does,
    /// stops its setup. A loaded model stays loaded.
    func updateCohere() {
        let s = Store.shared.settings
        if (s.engine == .cohere && !awaitingApproval) || (s.arabicEnabled && s.arabicModel == .cohere) {
            if !cohere.isPreparing { prepareCohere() }
            return
        }
        coherePrep?.cancel()
        coherePrep = nil
        cohere.cancelPrepare()
        setup.cohere = .idle
    }

    /// Sets up Cohere (downloading it the first time), with its progress in Settings. Also Settings' Retry: it
    /// replaces any pending retry. `retry`: false = one attempt.
    func prepareCohere(retry: Bool = true) {
        coherePrep?.cancel()
        guard !cohere.isReady else { setup.cohere = .ready; return }
        setup.cohere = .preparing(nil)
        coherePrep = prepareWithRetry("cohere", retry: retry, { [weak self, cohere] in
            try await cohere.prepare { @Sendable p in Task { @MainActor in self?.setup.progress(\.cohere, p) } }
        }, starting: { self.setup.cohere = .preparing(nil) },
           then: { self.setup.cohere = .ready }, failed: { self.setup.cohere = .failed; self.cohereFailedAt = Date() })
    }

    /// Sets up Arabic in the background, with its progress in Settings; the first time, this downloads
    /// Apple's Arabic model.
    func prepareArabic(retry: Bool = true) {
        arabicPrep?.cancel() // one retry loop at a time (a download in progress is joined, not restarted)
        guard !arabicEngine.isReady else { setup.arabic = .ready; return }
        setup.arabic = .preparing(nil)
        arabicPrep = prepareWithRetry("arabic", retry: retry, { [weak self, arabicEngine] in
            try await arabicEngine.prepare { @Sendable p in Task { @MainActor in self?.setup.progress(\.arabic, p) } }
        }, starting: { self.setup.arabic = .preparing(nil) },
           then: { self.setup.arabic = .ready }, failed: { self.setup.arabic = .failed })
    }

    /// Runs `prepare`; on failure logs the error kind, runs `failed` and, with `retry`, tries again after 60 s,
    /// then after 5 minutes. `starting` runs before each attempt, `then` once one succeeds, all on the main
    /// thread. Cancelling the task stops it.
    @discardableResult
    private func prepareWithRetry(_ name: String, retry: Bool = true, _ prepare: @escaping () async throws -> Void,
                                  starting: @escaping () -> Void = {}, then ready: @escaping () -> Void = {},
                                  failed: @escaping () -> Void = {}) -> Task<Void, Never> {
        Task { @MainActor in
            for delay in retry ? [0, 60, 300] : [0] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                starting()
                let t0 = Date()
                do {
                    try await prepare()
                    if Task.isCancelled { return }
                    log(String(format: "%@ ready %.1fs", name, Date().timeIntervalSince(t0)))
                    ready()
                    return
                } catch {
                    if Task.isCancelled { return }
                    log("\(name) prepare failed: \(errorKind(error))")
                    failed()
                }
            }
        }
    }

    /// "Speech model still downloading (42%)" when `engine`'s model is still being set up and not ready.
    func downloadNotice(for engine: EngineChoice) -> String? {
        let s = Store.shared.settings
        let phase: SetupPhase, ready: Bool
        switch engine {
        case .arabic: phase = setup.arabicPhase(s.arabicModel); ready = arabicReady
        case .base(.apple): phase = setup.phase(s.engine) ?? .idle; ready = apple.isReady // Apple was the fallback for the chosen one
        case .base(.parakeet): phase = setup.parakeet; ready = parakeet.isReady
        case .base(.cohere): phase = setup.cohere; ready = cohere.isReady
        case .none: return nil
        }
        guard !ready, case .preparing(let p) = phase else { return nil }
        return "Speech model still downloading" + (p.map { " (\(Int($0 * 100))%)" } ?? "")
    }

    /// The microphone isn't allowed: a recording is all zeros, or can't start.
    var micDenied: Bool { AVCaptureDevice.authorizationStatus(for: .audio) != .authorized }

    func sayMicDenied() { say("Allow Dictate to use the microphone") { Pane.open(Pane.microphone) } }

    /// A message in the pill (see `Pill.say`), unless a recording is under way: that shows the pill.
    func say(_ text: String, seconds: TimeInterval = 2.5, icon: String? = nil, button: String? = nil, action: (() -> Void)? = nil) {
        guard !isRecording else { return }
        pill.say(text, seconds: seconds, icon: icon, button: button, action: action)
    }

    /// A paste that couldn't be sent left the text on the clipboard.
    func noticeCopied(openAccessibility: Bool) {
        let text = openAccessibility ? "Copied: press ⌘V to paste. Dictate needs Accessibility to paste for you." : "Copied: press ⌘V to paste"
        say(text, action: openAccessibility ? { Pane.open(Pane.accessibility) } : nil)
    }

    /// `pasted` is `Paster.paste`'s result: false = it only copied, for want of Accessibility.
    func noticeIfCopied(_ pasted: Bool) { if !pasted { noticeCopied(openAccessibility: true) } }

    /// The engine for this dictation. Arabic: Arabic's chosen model, even when it isn't ready (it then throws,
    /// which beeps): Arabic speech never goes to an English engine. Otherwise the chosen engine if ready,
    /// else another ready one (logged), else Apple, which finishes its setup if its model is installed (the
    /// launch retries stop after 5 minutes).
    func pickEngine(arabic: Bool) -> (EngineChoice, Transcriber) {
        let s = Store.shared.settings
        let base = EngineSelector.choose(preferred: s.engine, parakeetReady: parakeet.isReady, appleReady: apple.isReady,
                                         cohereReady: cohere.isReady)
        let arabicTranscriber: Transcriber = s.arabicModel == .cohere ? CohereTranscriber(engine: cohere, language: .arabic) : arabicEngine
        switch EngineSelector.chooseForLanguage(arabic: arabic, arabicReady: arabicReady, base: base) {
        case .arabic:
            return (.arabic, arabicTranscriber)
        case .base(let engine):
            if engine != s.engine { log("fallback \(engine.rawValue)") }
            switch engine {
            case .parakeet: return (.base(engine), parakeet)
            case .apple: return (.base(engine), apple)
            case .cohere: return (.base(engine), CohereTranscriber(engine: cohere, language: nil))
            }
        case .none where arabic:
            log("arabic not ready")
            return (.arabic, arabicTranscriber)
        case .none:
            log("no engine ready; trying apple")
            return (.base(.apple), apple)
        }
    }

    /// The final text (spec §1): over 30 s with live words, the chunks plus the transcribed tail; otherwise,
    /// or when a chunk failed, the whole recording.
    private func transcribeFinal(_ audio: [Float], _ engine: EngineChoice, _ transcriber: Transcriber,
                                 live: LiveWords?) async throws -> String {
        let seconds = Double(audio.count) / 16000
        if let live, engine == .base(.parakeet), FinalText.useChunks(duration: seconds) {
            let t0 = Date()
            if let text = try await live.finish(audio) {
                log(String(format: "transcribe (parakeet, chunks) %.2fs for %.1fs audio", Date().timeIntervalSince(t0), seconds))
                return text
            }
            log("live words failed: transcribing the whole recording")
        }
        return try await transcribe(audio, engine, transcriber)
    }

    /// One engine's transcription, timed in the log.
    private func transcribe(_ samples: [Float], _ engine: EngineChoice, _ transcriber: Transcriber) async throws -> String {
        let t0 = Date()
        let text = try await transcriber.transcribe(samples)
        log(String(format: "transcribe (%@) %.2fs for %.1fs audio", engine.name, Date().timeIntervalSince(t0), Double(samples.count) / 16000))
        return text
    }

    /// Gives Parakeet the dictionary to boost, or none when boosting is off. Waits for the previous
    /// update, so a slow first download of the CTC model can't land after a newer dictionary.
    /// Skipped while Apple is chosen, and until Parakeet is ready: `prepareParakeet` calls it again then.
    func refreshBoosting() {
        guard Store.shared.settings.engine == .parakeet, parakeet.isReady else { return }
        let terms = Store.shared.settings.boostVocabulary ? Vocabulary.boostTerms(WordDictionary.shared.entries) : []
        let previous = boostTask
        boostTask = Task { @MainActor [parakeet] in
            await previous?.value
            let t0 = Date()
            do {
                try await parakeet.setBoostTerms(terms)
                boostRetry = false
                log(terms.isEmpty ? "boosting off" : String(format: "boosting %d words, ready %.1fs", terms.count, Date().timeIntervalSince(t0)))
            } catch {
                log("boosting failed: \(errorKind(error))")
                boostRetry = true
            }
        }
    }
}

private extension Job.Kind {
    var historyKind: Item.Kind {
        switch self {
        case .dictate: return .dictation
        case .edit: return .edit
        case .translate: return .translate
        }
    }
}

private extension EngineChoice {
    /// For the log: parakeet, apple, cohere or arabic.
    var name: String {
        switch self {
        case .base(let engine): return engine.rawValue
        case .arabic: return "arabic"
        case .none: return "none"
        }
    }
}
