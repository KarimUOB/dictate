// Dictate: system-wide dictation for macOS.
// Hotkey (fn alone / fn+Space / mouse button 4, read directly by the event tap; no Karabiner):
//   tap        -> start recording; tap again -> stop, transcribe, clean up, paste (+ Enter)
//   hold       -> record while held; release -> stop, transcribe, clean up, paste (+ Enter)
//   tap during cleanup -> skip cleanup, paste the raw transcript now
//   Esc while active   -> cancel
// Transcription: Parakeet (FluidAudio) by default, Apple's on-device SpeechAnalyzer when Parakeet isn't ready.
// Cleanup: a pre-warmed `claude -p` Haiku on the Claude subscription; if it fails, the raw transcript is pasted.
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
    let claude = WarmClaude()
    let recorder = Recorder()
    let history = History()
    let apple = AppleSpeech()
    lazy var parakeet = ParakeetEngine(model: Store.shared.settings.parakeetModel) // lazy: Store loads at launch
    var statusItem: NSStatusItem!
    var tap: CFMachPort?
    var dictWindow: NSWindow?
    var addWordWindow: NSWindow?
    var dictWatch: Any?
    var snipWatch: Any?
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
    var cleanupTask: Task<String, Error>?
    var skipCleanup = false
    var generation = 0
    var currentTarget: Target? // the dictation's target, from `captureTarget()` at recording start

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
        claude.prewarm()
        prepareEngines()
        dictWatch = WordDictionary.shared.$entries.dropFirst().debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.claude.refresh(); self?.refreshBoosting() }
        // receive(on:) so the sink reads the new value: @Published sends it before storing it.
        boostWatch = Store.shared.$settings.map(\.boostVocabulary).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshBoosting() }
        snipWatch = Snippets.shared.$items.dropFirst().debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.claude.refresh() }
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

    func startRecording() {
        do {
            try recorder.start()
            skipCleanup = false
            generation += 1
            let target = captureTarget()
            currentTarget = target
            checkTab(of: target, generation: generation)
            phase = .recording
            NSSound(named: "Tink")?.play()
        } catch {
            log("record start failed: \(error)")
            NSSound.beep()
        }
    }

    func cancel() {
        generation += 1
        _ = recorder.stop()
        claude.cancel(); cleanupTask?.cancel(); job?.cancel()
        phase = .idle
        NSSound(named: "Funk")?.play()
    }

    func finishRecording() {
        let samples = recorder.stop()
        let gen = generation
        NSSound(named: "Pop")?.play()
        guard samples.count > 16000 / 4 else { phase = .idle; return } // under 0.25s: ignore
        if Store.shared.settings.keepRecordingsForAB { saveRecordingForAB(samples) }
        let (engine, transcriber) = pickEngine()
        if boostRetry { refreshBoosting() }
        phase = .transcribing
        job = Task { @MainActor in
            var used = engine
            do {
                let raw: String
                do {
                    raw = try await transcribe(samples, engine, transcriber)
                } catch where engine == .parakeet && gen == generation && apple.isReady {
                    // Parakeet was ready but failed on this recording: try it once with Apple.
                    log("transcribe failed (parakeet): \(errorKind(error))")
                    log("fallback apple")
                    used = .apple
                    raw = try await transcribe(samples, .apple, apple)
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
                if Store.shared.settings.cleanupEnabled && !skipCleanup {
                    phase = .cleaning
                    let started = Date()
                    let t = Task { try await self.claude.cleanup(raw) }
                    cleanupTask = t
                    do { text = try await t.value; log(String(format: "cleanup %.2fs", Date().timeIntervalSince(started))) } catch {
                        if !skipCleanup { log("cleanup failed: \(error)") }
                        text = raw
                    }
                    guard gen == generation else { return }
                }
                text = Snippets.shared.expand(WordDictionary.shared.applyAliases(text))
                history.add(Item(text: text, raw: raw, date: Date()))
                phase = .idle
                Output.paste(text, thenEnter: pressEnterAfterPaste())
            } catch {
                log("transcribe failed (\(used.rawValue)): \(errorKind(error))")
                guard gen == generation else { return }
                phase = .idle
                NSSound.beep()
            }
        }
    }

    // MARK: Engines

    /// Sets up Apple's transcriber (the fallback) and, when it is the chosen engine, Parakeet.
    func prepareEngines() {
        prepareWithRetry("apple") { [apple] in try await apple.prepare() }
        if Store.shared.settings.engine == .parakeet {
            prepareWithRetry("parakeet (\(parakeet.model))", { [parakeet] in try await parakeet.prepare { _ in } },
                             then: { self.refreshBoosting() })
        }
    }

    /// Runs `prepare`; on failure logs the error kind and tries again after 60 s, then after 5 minutes.
    /// `then` runs on the main thread once it succeeds.
    private func prepareWithRetry(_ name: String, _ prepare: @escaping () async throws -> Void,
                                  then ready: @escaping () -> Void = {}) {
        Task { @MainActor in
            for delay in [0, 60, 300] {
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

    /// The engine for this dictation: the chosen one if ready, else the other (logged), else Apple,
    /// which finishes its setup if its model is installed (the launch retries stop after 5 minutes).
    func pickEngine() -> (Engine, Transcriber) {
        let preferred = Store.shared.settings.engine
        guard let engine = EngineSelector.choose(preferred: preferred, parakeetReady: parakeet.isReady, appleReady: apple.isReady)
        else {
            log("no engine ready; trying apple")
            return (.apple, apple)
        }
        if engine != preferred { log("fallback \(engine.rawValue)") }
        return (engine, engine == .parakeet ? parakeet : apple)
    }

    /// One engine's transcription, timed in the log.
    private func transcribe(_ samples: [Float], _ engine: Engine, _ transcriber: Transcriber) async throws -> String {
        let t0 = Date()
        let text = try await transcriber.transcribe(samples)
        log(String(format: "transcribe (%@) %.2fs for %.1fs audio", engine.rawValue, Date().timeIntervalSince(t0), Double(samples.count) / 16000))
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
