import AVFoundation
import Speech

// MARK: - Apple on-device transcription (SpeechAnalyzer, macOS 26+)

enum AppleSpeech {
    static func transcriber() async -> SpeechTranscriber {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        return SpeechTranscriber(locale: locale, preset: .transcription)
    }

    /// Download the speech model once if macOS doesn't have it yet.
    static func ensureModel(_ t: SpeechTranscriber) async throws {
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            log("downloading Apple speech model…")
            try await req.downloadAndInstall()
            log("Apple speech model installed")
        }
    }

    static func prewarm() { Task { try? await ensureModel(await transcriber()) } }

    static func transcribe(_ samples: [Float]) async throws -> String {
        let t = await transcriber()
        try await ensureModel(t)
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
            throw DictateError(description: "Apple speech: no audio format")
        }
        // Our recording is 16 kHz mono Float32; convert to whatever the model wants.
        let src = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let inBuf = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: AVAudioFrameCount(samples.count))!
        inBuf.frameLength = inBuf.frameCapacity
        samples.withUnsafeBufferPointer { inBuf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        var buf = inBuf
        if fmt != src {
            guard let conv = AVAudioConverter(from: src, to: fmt),
                  let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(samples.count) * fmt.sampleRate / 16000) + 64)
            else { throw DictateError(description: "Apple speech: cannot convert audio") }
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
}
