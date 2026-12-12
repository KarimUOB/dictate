// Dictate: system-wide dictation for macOS.
// Hotkey (fn alone / fn+Space / mouse button 4, read directly by the event tap; no Karabiner):
//   tap        -> start recording; tap again -> stop, transcribe, clean up, paste (+ Enter)
//   hold       -> record while held; release -> stop, transcribe, clean up, paste (+ Enter)
//   tap during cleanup -> skip cleanup, paste the raw transcript now
//   Esc while active   -> cancel
// Transcription: Apple's on-device SpeechAnalyzer (default) or T3 Code's local server (Parakeet), menu toggle.
// Cleanup: a pre-warmed `claude -p` Haiku on the Claude subscription, T3 as fallback.

import AVFoundation
import AppKit
import ApplicationServices
import Combine
import DictateCore

// MARK: - App

enum Phase { case idle, recording, transcribing, cleaning }

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let backend = T3Backend()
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

    /// Until Task 4's rule-based auto-send: on = the T3 entries migration writes (app rule + its localhost tab), off = none.
    var autoSend: Bool {
        get { Store.shared.settings.appRules.contains { $0.autoSend } || !Store.shared.settings.autoSendURLs.isEmpty }
        set {
            let t3 = Settings.migrated(existingUser: true, oldCleanup: nil, oldAutoSend: newValue, t3Port: t3Port())
            var s = Store.shared.settings
            s.appRules = t3.appRules
            s.autoSendURLs = t3.autoSendURLs
            Store.shared.settings = s
        }
    }
    var useT3Transcription: Bool {
        get { UserDefaults.standard.bool(forKey: "useT3Transcription") }
        set { UserDefaults.standard.set(newValue, forKey: "useT3Transcription") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        _ = Store.shared // load settings.json, or migrate on first run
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
                let raw = useT3Transcription ? try await backend.transcribe(samples) : try await AppleSpeech.transcribe(samples)
                log(String(format: "transcribe (%@) %.2fs for %.1fs audio", useT3Transcription ? "t3" : "apple", Date().timeIntervalSince(t0), Double(samples.count) / 16000))
                guard gen == generation else { return }
                guard !raw.isEmpty else { phase = .idle; return }
                var text = raw
                if let snip = Snippets.shared.exactMatch(raw) {
                    history.add(Item(text: snip, raw: raw, date: Date()))
                    phase = .idle
                    Output.paste(snip, thenEnter: autoSend && isT3Frontmost())
                    return
                }
                if Store.shared.settings.cleanupEnabled && !skipCleanup {
                    phase = .cleaning
                    let started = Date()
                    let t = Task { () throws -> String in
                        do { return try await self.claude.cleanup(raw) } catch {
                            if Task.isCancelled || self.skipCleanup { throw error }
                            log("warm claude failed (\(error)); falling back to T3 cleanup")
                            return try await self.backend.cleanup(raw)
                        }
                    }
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
                Output.paste(text, thenEnter: autoSend && isT3Frontmost())
            } catch {
                log("transcribe failed: \(error)")
                guard gen == generation else { return }
                phase = .idle
                NSSound.beep()
            }
        }
    }
}
