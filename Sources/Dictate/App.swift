// Dictate: system-wide dictation for macOS.
// Hotkey (fn alone / fn+Space / mouse button 4, read directly by the event tap; no Karabiner):
//   tap        -> start recording; tap again -> stop, transcribe, clean up, paste (+ Enter)
//   hold       -> record while held; release -> stop, transcribe, clean up, paste (+ Enter)
//   tap during cleanup -> skip cleanup, paste the raw transcript now
//   Esc while active   -> cancel
// Transcription: Apple's on-device SpeechAnalyzer.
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
    var statusItem: NSStatusItem!
    var tap: CFMachPort?
    var dictWindow: NSWindow?
    var addWordWindow: NSWindow?
    var dictWatch: Any?
    var snipWatch: Any?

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
        AppleSpeech.prewarm()
        dictWatch = WordDictionary.shared.$entries.dropFirst().debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.claude.refresh() }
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
        phase = .transcribing
        job = Task { @MainActor in
            do {
                let t0 = Date()
                let raw = try await AppleSpeech.transcribe(samples)
                log(String(format: "transcribe (apple) %.2fs for %.1fs audio", Date().timeIntervalSince(t0), Double(samples.count) / 16000))
                guard gen == generation else { return }
                guard !raw.isEmpty else { phase = .idle; return }
                var text = raw
                if let snip = Snippets.shared.exactMatch(raw) {
                    history.add(Item(text: snip, raw: raw, date: Date()))
                    phase = .idle
                    Output.paste(snip, thenEnter: currentTarget?.autoSend == true)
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
                Output.paste(text, thenEnter: currentTarget?.autoSend == true)
            } catch {
                log("transcribe failed: \(error)")
                guard gen == generation else { return }
                phase = .idle
                NSSound.beep()
            }
        }
    }
}
