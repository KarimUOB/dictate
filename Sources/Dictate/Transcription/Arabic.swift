import AVFoundation
import Speech

// MARK: - Arabic (optional, "Add Arabic…"): Apple's on-device DictationTranscriber for ar-SA.
// SpeechTranscriber has no Arabic, so this is the older dictation model, which runs on device with no
// extra download beyond Apple's own. Another engine can replace it by keeping `isReady`,
// `prepare(progress:)` and `transcribe`; the app uses nothing else.

final class ArabicEngine: Transcriber {
    private struct Setup { let locale: Locale; let format: AVAudioFormat }
    private let lock = NSLock()
    private var setup: Setup?
    private var preparing: Task<Void, Error>?

    var isReady: Bool { lock.withLock { setup != nil } }
    var isPreparing: Bool { lock.withLock { preparing != nil } }

    /// Downloads Apple's Arabic model if macOS doesn't have it yet, then picks the audio format.
    /// A call while another is running waits for that one (one download), and gets no progress.
    func prepare(progress: @escaping (Double) -> Void) async throws {
        if isReady { return }
        let task = lock.withLock { () -> Task<Void, Error> in
            if let running = preparing { return running }
            let t = Task {
                defer { self.lock.withLock { self.preparing = nil } }
                try await self.load(progress)
            }
            preparing = t
            return t
        }
        try await task.value
    }

    private func load(_ progress: @escaping (Double) -> Void) async throws {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "ar_SA")) else {
            throw TranscriberError.unsupportedLocale
        }
        let module = Self.module(locale)
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            log("downloading Apple Arabic model…")
            let watch = req.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
            defer { watch.invalidate() }
            try await req.downloadAndInstall()
            log("Apple Arabic model installed")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw TranscriberError.noAudioFormat
        }
        lock.withLock { setup = Setup(locale: locale, format: format) }
    }

    /// Never prepares: the app checks `isReady` first and prepares in the background.
    func transcribe(_ samples: [Float]) async throws -> String {
        guard let setup = lock.withLock({ self.setup }) else { throw TranscriberError.notReady }
        let text = try await analyze(samples, with: Self.module(setup.locale), format: setup.format) { $0.text }
        // Apple starts the text with an invisible direction mark (U+200F), which would be pasted too.
        return String(String.UnicodeScalarView(text.unicodeScalars.drop { [0x200E, 0x200F, 0x061C].contains($0.value) }))
    }

    /// Punctuation on, final results only.
    private static func module(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, preset: .longDictation)
    }
}
