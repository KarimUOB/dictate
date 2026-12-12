// Dictate: system-wide dictation for macOS.
// Hotkey (fn alone / fn+Space / mouse button 4, read directly by the event tap; no Karabiner):
//   tap        -> start recording; tap again -> stop, transcribe, clean up, paste (+ Enter)
//   hold       -> record while held; release -> stop, transcribe, clean up, paste (+ Enter)
//   tap during cleanup -> skip cleanup, paste the raw transcript now
//   Esc while active   -> cancel
// Transcription: Parakeet (FluidAudio) by default, Apple's on-device SpeechAnalyzer when Parakeet isn't ready.
//   Arabic (optional, "Add Arabic…" in the menu): Apple's DictationTranscriber, never an English engine.
// Cleanup: the user's own `claude` (pre-warmed `claude -p`) or `codex` login; short clean dictations skip it, and
//   if it fails or no CLI is found, the raw transcript is pasted.
// Auto-send (Enter after pasting): decided at recording start from the app rules and web addresses in settings.json.

import AVFoundation
import AppKit
import ApplicationServices
import Combine
import DictateCore
import Security

// MARK: - App

enum Phase { case idle, recording, transcribing, cleaning }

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
    var phase: Phase = .idle { didSet { updateIcon(); let p = phase; DispatchQueue.main.async { self.pill.show(p) } } }
    var pressStart: Date?
    var pressStartedRecording = false
    var fnDown = false, fnUsed = false, fnFired = false, spaceFired = false
    var fnHold: DispatchWorkItem?
    var job: Task<Void, Never>?
    var cleanupJob: (cli: WarmCLI, id: UUID)? // the cleanup running now, for skip and cancel
    var skipCleanup = false
    var generation = 0
    var currentTarget: Target? // the dictation's target, from `captureTarget()` at recording start
    var currentArabic = false // the dictation is in Arabic, decided at recording start

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        _ = Store.shared // load settings.json, or migrate on first run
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
            skipCleanup = false
            generation += 1
            currentArabic = arabic
            let target = captureTarget()
            currentTarget = target
            checkTab(of: target, generation: generation)
            phase = .recording
            NSSound(named: "Tink")?.play()
        } catch {
            log("record start failed: \(errorKind(error))")
            NSSound.beep()
        }
    }

    func cancel() {
        generation += 1
        _ = recorder.stop()
        if let c = cleanupJob { c.cli.cancel(jobID: c.id) }
        job?.cancel()
        phase = .idle
        NSSound(named: "Funk")?.play()
    }

    func finishRecording() {
        let samples = recorder.stop()
        let gen = generation
        NSSound(named: "Pop")?.play()
        guard samples.count > 16000 / 4 else { phase = .idle; return } // under 0.25s: ignore
        if Store.shared.settings.keepRecordingsForAB { saveRecordingForAB(samples, arabic: currentArabic) }
        let (engine, transcriber) = pickEngine(arabic: currentArabic)
        if boostRetry { refreshBoosting() }
        phase = .transcribing
        job = Task { @MainActor in
            var used = engine
            do {
                let raw: String
                do {
                    raw = try await transcribe(samples, engine, transcriber)
                } catch where engine == .base(.parakeet) && gen == generation && apple.isReady {
                    // Parakeet was ready but failed on this recording: try it once with Apple.
                    log("transcribe failed (parakeet): \(errorKind(error))")
                    log("fallback apple")
                    used = .base(.apple)
                    raw = try await transcribe(samples, used, apple)
                }
                guard gen == generation else { return }
                guard !raw.isEmpty else { phase = .idle; return }
                var text = raw
                if let snip = Snippets.shared.exactMatch(raw) {
                    history.add(Item(text: snip, raw: raw, date: Date()))
                    phase = .idle
                    Output.paste(snip, thenEnter: pressEnterAfterPaste())
                    return
                }
                // No CLI found = cleanup off. Short clean dictations skip the AI.
                let s = Store.shared.settings
                if s.cleanupEnabled && !skipCleanup, let cli = cleaners[s.provider], cli.isInstalled {
                    if s.skipShortDictations && CleanupPolicy.shouldSkip(raw) {
                        text = CleanupPolicy.quickFormat(raw)
                    } else {
                        phase = .cleaning
                        let started = Date(), id = UUID()
                        cleanupJob = (cli, id)
                        do {
                            let cleaned = try await cli.run(userMessage(CleanupInput(transcript: raw, style: .standard, context: nil)), jobID: id)
                            log(String(format: "cleanup (%@) %.2fs, %d -> %d chars", s.provider.rawValue,
                                       Date().timeIntervalSince(started), raw.count, cleaned.count))
                            if !skipCleanup { text = cleaned } // a skip that raced the answer still pastes raw
                        } catch {
                            if !skipCleanup {
                                log(String(format: "cleanup (%@) failed: %@ after %.1fs", s.provider.rawValue,
                                           WarmCLI.kind(error), Date().timeIntervalSince(started)))
                            }
                        }
                        cleanupJob = nil
                        guard gen == generation else { return }
                    }
                }
                text = Snippets.shared.expand(WordDictionary.shared.applyAliases(text))
                history.add(Item(text: text, raw: raw, date: Date()))
                phase = .idle
                Output.paste(text, thenEnter: pressEnterAfterPaste())
            } catch {
                log("transcribe failed (\(used.name)): \(errorKind(error))")
                guard gen == generation else { return }
                phase = .idle
                NSSound.beep()
            }
        }
    }

    /// Gives each cleanup CLI its config: the current settings, dictionary and snippets for the chosen
    /// provider while cleanup is on (its idle process restarts), nothing for the other (it stops).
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
