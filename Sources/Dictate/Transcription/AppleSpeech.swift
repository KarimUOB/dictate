import AVFoundation
import Speech

// MARK: - Apple on-device transcription (SpeechAnalyzer, macOS 26+)

final class AppleSpeech: Transcriber {
    private struct Setup { let locale: Locale; let format: AVAudioFormat }
    private let lock = NSLock()
    private var setup: Setup?

    var isReady: Bool { lock.withLock { setup != nil } }

    /// Picks the locale and audio format once, and downloads the speech model if macOS doesn't have it yet.
    func prepare() async throws {
        if isReady { return }
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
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
        // Launch retries end after 5 minutes; a dictation after that still gets another try.
        if !isReady { try await prepare() }
        guard let setup = lock.withLock({ self.setup }) else { throw TranscriberError.notReady }
        // A fresh module per dictation: a module can join only one analyzer, and reusing one crashes Speech.
        let t = Self.module(setup.locale)
        let fmt = setup.format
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
        let analyzer = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let collect = Task { try await t.results.reduce(into: "") { $0 += String($1.text.characters) } }
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        cont.yield(AnalyzerInput(buffer: buf)); cont.finish()
        try await analyzer.start(inputSequence: stream)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func module(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, preset: .transcription)
    }
}
