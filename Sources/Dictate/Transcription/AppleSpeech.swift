import AVFoundation
import DictateCore
import Speech

// MARK: - Apple on-device transcription (SpeechAnalyzer, macOS 26+)

final class AppleSpeech: Transcriber {
    private struct Setup { let locale: Locale; let format: AVAudioFormat }
    private let lock = NSLock()
    private var setup: Setup?
    private var preparingInBackground = false

    var isReady: Bool { lock.withLock { setup != nil } }

    /// Picks the locale and audio format once, and downloads the speech model if macOS doesn't have it yet.
    func prepare() async throws {
        if isReady { return }
        let locale = await Self.locale()
        let t = Self.module(locale)
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            log("downloading Apple speech model…")
            try await req.downloadAndInstall()
            log("Apple speech model installed")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
            throw TranscriberError.noAudioFormat
        }
        lock.withLock { setup = Setup(locale: locale, format: format) }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        // Launch retries end after 5 minutes, so a dictation finishes the setup itself, but only when the
        // model is installed: it never waits on a download. Otherwise the download starts in the background
        // and this dictation fails at once (beep).
        if !isReady {
            guard await Self.modelInstalled() else {
                prepareInBackground()
                throw TranscriberError.notReady
            }
            try await prepare()
        }
        guard let setup = lock.withLock({ self.setup }) else { throw TranscriberError.notReady }
        return try await analyze(samples, with: Self.module(setup.locale), format: setup.format) { $0.text }
    }

    /// One background prepare at a time; its failure is logged (error kind only).
    private func prepareInBackground() {
        let start = lock.withLock { () -> Bool in
            if preparingInBackground { return false }
            preparingInBackground = true
            return true
        }
        guard start else { return }
        Task {
            do { try await prepare() } catch { log("apple prepare failed: \(errorKind(error))") }
            lock.withLock { preparingInBackground = false }
        }
    }

    private static func locale() async -> Locale {
        await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
    }

    /// Whether macOS has the model for our locale. Not `AssetInventory.status`: in a process that hasn't
    /// asked for an installation request yet, it reports an installed model as `.supported`.
    private static func modelInstalled() async -> Bool {
        let id = await locale().identifier(.bcp47)
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == id }
    }

    private static func module(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, preset: .transcription)
    }
}

/// One SpeechAnalyzer pass over a recording (16 kHz mono Float32), converted to `fmt`. `module` must be new:
/// a module can join only one analyzer, and reusing one crashes Speech. `text` reads one result's text.
func analyze<M: SpeechModule>(_ samples: [Float], with module: M, format fmt: AVAudioFormat,
                              text: @escaping @Sendable (M.Result) -> AttributedString) async throws -> String {
    // Our recording is 16 kHz mono Float32; convert to whatever the model wants.
    let inBuf = AVAudioPCMBuffer.mono16k(samples)
    var buf = inBuf
    if fmt != inBuf.format {
        guard let conv = AVAudioConverter(from: inBuf.format, to: fmt),
              let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(samples.count) * fmt.sampleRate / 16000) + 64)
        else { throw TranscriberError.cannotConvertAudio }
        var fed = false; var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuf
        }
        if let err { throw err }
        buf = out
    }
    let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
    let collect = Task { try await module.results.reduce(into: "") { $0 += String(text($1).characters) } }
    defer { collect.cancel() } // the analyzer can throw before the results end
    let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
    cont.yield(AnalyzerInput(buffer: buf)); cont.finish()
    try await analyzer.start(inputSequence: stream)
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    return try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
}
