// Dictate: system-wide dictation for macOS.
// Hotkey (fn alone / fn+Space / mouse button 4, read directly by the event tap; no Karabiner):
//   tap        -> start recording; tap again -> stop, transcribe, clean up, paste (+ Enter)
//   hold       -> record while held; release -> stop, transcribe, clean up, paste (+ Enter)
//   tap while processing -> the newest dictation skips cleanup and pastes raw, or, with "Tap while
//                           processing" set to new recording, another dictation starts
//   Esc while active     -> cancel the newest dictation only
// Overlap: dictations transcribe and clean up side by side, and paste in spoken order, each into the app
//   it was started in.
// Transcription: Parakeet (FluidAudio) by default, Apple's on-device SpeechAnalyzer when Parakeet isn't ready.
//   Arabic (optional, "Add Arabic…" in the menu): Apple's DictationTranscriber, never an English engine.
// Cleanup: the user's own `claude` (pre-warmed `claude -p`) or `codex` login; short clean dictations skip it, and
//   if it fails or no CLI is found, the raw transcript is pasted.
// Auto-send (Enter after pasting): decided at recording start from the app rules and web addresses in settings.json.
// Paste: Cmd+V marked so clipboard managers skip it, then the clipboard is put back; typed instead when the
//   focused text field ignores the paste. While recording, the output is muted; quiet speech is boosted
//   before transcription (both settings).

import AVFoundation
import AppKit
import ApplicationServices
import Combine
import DictateCore
import Security

// MARK: - App

/// One dictation, from recording start until it is pasted or dropped.
struct Job {
    enum Stage { case recording, transcribing, cleaning }
    let id: UUID // also its cleanup's job id
    var target: Target
    var stage = Stage.recording
    var raw: String? // the transcript, once there is one
    var skipCleanup = false
    var arabic: Bool // decided at recording start
    var task: Task<Void, Never>? // its transcription and cleanup
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let cleaners: [Provider: WarmCLI] = [.claude: WarmCLI(.claude), .codex: WarmCLI(.codex)]
    let recorder = Recorder()
    let history = History()
    let apple = AppleSpeech()
    lazy var parakeet = ParakeetEngine(model: Store.shared.settings.parakeetModel) // lazy: Store loads at launch
    let arabicEngine = ArabicEngine()
    var statusItem: NSStatusItem!
    var tap: CFMachPort?
    var dictWindow: NSWindow?
    var addWordWindow: NSWindow?
    var dictWatch: Any?
    var snipWatch: Any?
    var cleanupWatch: Any?
    var boostWatch: Any?
    var boostTask: Task<Void, Never>?
    var boostRetry = false // the last boosting update failed: try again at the next dictation

    let pill = Pill()
    /// Dictations in progress, oldest first. Only the newest can be recording (one mic). The pill and
    /// the menu-bar icon show the newest.
    var jobs: [Job] = [] {
        didSet {
            let stage = jobs.last?.stage
            guard stage != oldValue.last?.stage else { return }
            updateIcon()
            DispatchQueue.main.async { self.pill.show(stage) }
        }
    }
    var waiting: [UUID: Job] = [:] // finished, waiting for an earlier dictation to paste
    var pasteQueue = PasteQueue()
    var pasting: Task<Void, Never>? // the paste in progress: the next one waits for it
    var pressStart: Date?
    var pressStartedRecording = false
    var fnDown = false, fnUsed = false, fnFired = false, spaceFired = false
    var fnHold: DispatchWorkItem?

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        _ = Store.shared // load settings.json, or migrate on first run
        AudioMute.onLaunch() // unmute if Dictate died while recording
        // Drop the old transcription server's token from the Keychain (a no-op once it is gone).
        DispatchQueue.global(qos: .utility).async {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dictate-t3-token"] as CFDictionary)
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu(); menu.delegate = self; statusItem.menu = menu
        updateIcon()
        AVCaptureDevice.requestAccess(for: .audio) { ok in log("mic access: \(ok)") }
        recorder.onLevel = { [weak self] l in self?.pill.level(l) }
        if !CGPreflightListenEventAccess() { log("input monitoring not granted; requesting"); CGRequestListenEventAccess() }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) { log("accessibility not yet granted") }
        // Find CLIs in the login shell's PATH too, then start the cleanup process.
        DispatchQueue.global(qos: .utility).async {
            LoginShell.capturePATH()
            DispatchQueue.main.async { self.refreshCleanup() }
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
        installTap()
        // Keep retrying until Accessibility is granted, so no restart is needed.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if self.tap != nil { t.invalidate(); return }
            if AXIsProcessTrusted() && CGPreflightListenEventAccess() { self.installTap() }
        }
        log("started")
    }

    func applicationWillTerminate(_ n: Notification) { AudioMute.restore() }

    // MARK: Flow

    /// The menu's Arabic toggle: dictations started by `.dictate` are in Arabic while it is on.
    var arabicToggleOn: Bool { let s = Store.shared.settings; return s.arabicEnabled && s.arabicActive }

    /// `arabic`: the dictation is in Arabic (`arabicToggleOn` for `.dictate`; `.dictateArabic` always).
    /// Arabic that isn't ready beeps at once instead of recording, and its setup starts in the background.
    func startRecording(arabic: Bool) {
        if arabic && !arabicEngine.isReady {
            log("arabic not ready")
            // One attempt; the launch retries may have ended. Never downloads unless Arabic was added.
            if Store.shared.settings.arabicEnabled && !arabicEngine.isPreparing { prepareArabic(retry: false) }
            NSSound.beep()
            return
        }
        do {
            try recorder.start()
            let s = Store.shared.settings
            if s.cleanupEnabled { cleaners[s.provider]?.prewarm() } // no-op if one is waiting already
            let job = Job(id: UUID(), target: captureTarget(), arabic: arabic)
            pasteQueue.enqueue(job.id)
            jobs.append(job)
            checkTab(of: job)
            let tink = NSSound(named: "Tink")
            tink?.play()
            if s.muteWhileRecording { AudioMute.muteIfNeeded(after: tink?.duration ?? 0) } // after the sound is heard
        } catch {
            log("record start failed: \(errorKind(error))")
            AudioMute.restore()
            NSSound.beep()
        }
    }

    var isRecording: Bool { jobs.last?.stage == .recording }

    func jobIndex(_ id: UUID) -> Int? { jobs.firstIndex { $0.id == id } }

    /// Esc (and, from Task 14, the pill's X): cancels the newest dictation only. Earlier ones carry on.
    func cancelShown() {
        guard let job = jobs.last else { return }
        if job.stage == .recording { _ = recorder.stop(); AudioMute.restore() }
        settle(job.id, nil)
        job.task?.cancel()
        cleaners.values.forEach { $0.cancel(jobID: job.id) } // a no-op unless it is cleaning
        NSSound(named: "Funk")?.play()
    }

    /// A tap while processing (by default) and, from Task 14, a click on the pill: the newest dictation
    /// skips cleanup and pastes raw.
    func skipShown() {
        guard let i = jobs.indices.last else { return }
        switch jobs[i].stage {
        case .recording: break
        case .transcribing: jobs[i].skipCleanup = true // skip cleanup once the transcript lands
        case .cleaning:
            let id = jobs[i].id
            if let raw = jobs[i].raw { settle(id, expanded(raw), raw: true) }
            cleaners.values.forEach { $0.cancel(jobID: id) }
        }
    }

    func finishRecording() {
        guard let i = jobs.indices.last, jobs[i].stage == .recording else { return }
        let samples = recorder.stop()
        AudioMute.restore() // before the sound, so it is heard
        NSSound(named: "Pop")?.play()
        let job = jobs[i]
        guard samples.count > 16000 / 4 else { settle(job.id, nil); return } // under 0.25s: ignore
        let s = Store.shared.settings
        if s.keepRecordingsForAB { saveRecordingForAB(samples, arabic: job.arabic) } // as recorded, not boosted
        let audio = s.boostQuietSpeech ? AudioMath.normalize(samples) : samples
        let (engine, transcriber) = pickEngine(arabic: job.arabic)
        if boostRetry { refreshBoosting() }
        jobs[i].stage = .transcribing
        jobs[i].task = Task { @MainActor in await self.process(job.id, audio, engine, transcriber) }
        DispatchQueue.main.asyncAfter(deadline: .now() + transcribeDeadline(audioSeconds: Double(samples.count) / 16000)) {
            guard let i = self.jobIndex(job.id), self.jobs[i].stage == .transcribing else { return }
            log("transcribe timeout")
            NSSound.beep()
            self.jobs[i].task?.cancel()
            self.settle(job.id, nil) // a late transcript finds the job gone and is ignored
        }
    }

    /// Transcribes and cleans up one dictation, then settles it. Stops quietly once it is cancelled.
    @MainActor private func process(_ id: UUID, _ samples: [Float], _ engine: EngineChoice, _ transcriber: Transcriber) async {
        var used = engine
        let raw: String
        do {
            do {
                raw = try await transcribe(samples, engine, transcriber)
            } catch where engine == .base(.parakeet) && jobIndex(id) != nil && apple.isReady {
                // Parakeet was ready but failed on this recording: try it once with Apple.
                log("transcribe failed (parakeet): \(errorKind(error))")
                log("fallback apple")
                used = .base(.apple)
                raw = try await transcribe(samples, used, apple)
            }
        } catch {
            guard jobIndex(id) != nil else { return } // cancelled
            log("transcribe failed (\(used.name)): \(errorKind(error))")
            NSSound.beep()
            settle(id, nil)
            return
        }
        guard let i = jobIndex(id) else { return } // cancelled
        jobs[i].raw = raw
        guard !raw.isEmpty else { settle(id, nil); return }
        if let snip = Snippets.shared.exactMatch(raw) { settle(id, snip); return }
        // Cleanup off or skipped, or no CLI found: the transcript as it is. Short clean dictations skip the AI.
        let s = Store.shared.settings
        guard s.cleanupEnabled, !jobs[i].skipCleanup, let cli = cleaners[s.provider], cli.isInstalled else {
            settle(id, expanded(raw)); return
        }
        if s.skipShortDictations && CleanupPolicy.shouldSkip(raw) {
            settle(id, expanded(CleanupPolicy.quickFormat(raw))); return
        }
        jobs[i].stage = .cleaning
        let started = Date()
        do {
            let cleaned = try await cli.run(userMessage(CleanupInput(transcript: raw, style: .standard, context: nil)), jobID: id)
            log(String(format: "cleanup (%@) %.2fs, %d -> %d chars", s.provider.rawValue,
                       Date().timeIntervalSince(started), raw.count, cleaned.count))
            settle(id, expanded(cleaned)) // ignored if a skip got there first
        } catch {
            guard jobIndex(id) != nil else { return } // skipped or cancelled: settled already, not a failure
            log(String(format: "cleanup (%@) failed: %@ after %.1fs", s.provider.rawValue,
                       WarmCLI.kind(error), Date().timeIntervalSince(started)))
            settle(id, expanded(raw), raw: true)
        }
    }

    /// Dictionary aliases, then snippets.
    private func expanded(_ text: String) -> String { Snippets.shared.expand(WordDictionary.shared.applyAliases(text)) }

    /// The dictation is done: `text` pastes in its place in spoken order (`raw`: cleanup failed or was
    /// skipped), or nil drops it. Pastes whatever this unblocks. The first call per dictation wins.
    func settle(_ id: UUID, _ text: String?, raw: Bool = false) {
        guard let i = jobIndex(id) else { return }
        let job = jobs.remove(at: i)
        let ready: [(UUID, String)]
        if let text {
            waiting[id] = job
            ready = raw ? pasteQueue.fail(id, raw: text) : pasteQueue.complete(id, text: text)
        } else {
            ready = pasteQueue.cancel(id)
        }
        for (id, text) in ready {
            guard let job = waiting.removeValue(forKey: id) else { continue }
            history.add(Item(text: text, raw: job.raw ?? text, date: Date()))
            let previous = pasting
            pasting = Task { @MainActor in
                await previous?.value
                await self.paste(text, into: job.target)
            }
        }
    }

    // MARK: Actions

    /// What a shortcut does. Task 12 binds shortcuts to these; the dictation and AI actions are wired in Tasks 11-12.
    func perform(_ action: Action) {
        switch action {
        case .pasteLast: pasteLast()
        case .dictate, .dictateArabic, .edit, .translate: break
        }
    }

    /// The latest dictation, pasted again into the frontmost app (no Enter), after any paste in progress.
    func pasteLast() {
        guard let text = history.items.first?.text else { NSSound.beep(); return }
        let previous = pasting
        pasting = Task { @MainActor in
            await previous?.value
            await Paster.paste(text, enter: false, typingFallback: Store.shared.settings.typingFallback)
        }
    }

    /// Gives each cleanup CLI its config: the current settings, dictionary and snippets for the chosen
    /// provider while cleanup is on (its idle process restarts if that changed), nothing for the other (it stops).
    func refreshCleanup() {
        let s = Store.shared.settings
        let prompt = Prompts.cleanupSystem(hints: WordDictionary.shared.promptHint() + Snippets.shared.promptHint())
        for (p, cli) in cleaners {
            guard s.cleanupEnabled, p == s.provider else { cli.refresh(nil); continue }
            let (model, effort) = p == .claude ? (s.claudeModel, s.claudeEffort) : (s.codexModel, s.codexEffort)
            cli.refresh(.init(model: ModelCatalog.resolve(p, model), effort: effort, systemPrompt: prompt))
        }
    }

    // MARK: Engines

    /// Sets up Apple's transcriber (the fallback), Parakeet when it is the chosen engine, and Arabic once added.
    func prepareEngines() {
        prepareWithRetry("apple") { [apple] in try await apple.prepare() }
        if Store.shared.settings.engine == .parakeet {
            prepareWithRetry("parakeet (\(parakeet.model))", { [parakeet] in try await parakeet.prepare { _ in } },
                             then: { self.refreshBoosting() })
        }
        if Store.shared.settings.arabicEnabled { prepareArabic() }
    }

    /// Sets up Arabic in the background; the first time, this downloads Apple's Arabic model.
    func prepareArabic(retry: Bool = true) {
        prepareWithRetry("arabic", retry: retry) { [arabicEngine] in try await arabicEngine.prepare { _ in } }
    }

    /// Runs `prepare`; on failure logs the error kind and, with `retry`, tries again after 60 s, then after
    /// 5 minutes. `then` runs on the main thread once it succeeds.
    private func prepareWithRetry(_ name: String, retry: Bool = true, _ prepare: @escaping () async throws -> Void,
                                  then ready: @escaping () -> Void = {}) {
        Task { @MainActor in
            for delay in retry ? [0, 60, 300] : [0] {
                try? await Task.sleep(for: .seconds(delay))
                let t0 = Date()
                do {
                    try await prepare()
                    log(String(format: "%@ ready %.1fs", name, Date().timeIntervalSince(t0)))
                    ready()
                    return
                } catch {
                    log("\(name) prepare failed: \(errorKind(error))")
                }
            }
        }
    }

    /// The engine for this dictation. Arabic: the Arabic engine, even when it isn't ready (it then throws,
    /// which beeps): Arabic speech never goes to an English engine. Otherwise the chosen engine if ready,
    /// else the other (logged), else Apple, which finishes its setup if its model is installed (the launch
    /// retries stop after 5 minutes).
    func pickEngine(arabic: Bool) -> (EngineChoice, Transcriber) {
        let preferred = Store.shared.settings.engine
        let base = EngineSelector.choose(preferred: preferred, parakeetReady: parakeet.isReady, appleReady: apple.isReady)
        switch EngineSelector.chooseForLanguage(arabic: arabic, arabicReady: arabicEngine.isReady, base: base) {
        case .arabic:
            return (.arabic, arabicEngine)
        case .base(let engine):
            if engine != preferred { log("fallback \(engine.rawValue)") }
            return (.base(engine), engine == .parakeet ? parakeet : apple)
        case .none where arabic:
            log("arabic not ready")
            return (.arabic, arabicEngine)
        case .none:
            log("no engine ready; trying apple")
            return (.base(.apple), apple)
        }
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
    /// Skipped until Parakeet is ready: `prepareEngines` calls it again then.
    func refreshBoosting() {
        guard parakeet.isReady else { return }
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

private extension EngineChoice {
    /// For the log: parakeet, apple or arabic.
    var name: String {
        switch self {
        case .base(let engine): return engine.rawValue
        case .arabic: return "arabic"
        case .none: return "none"
        }
    }
}
