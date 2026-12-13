import FluidAudio
import Foundation

// MARK: - Cohere Transcribe 2.0 Nano (FluidAudio, on the Neural Engine): 14 languages, Arabic among them.
// One engine serves dictation (it detects the language) and Arabic (it is told), so the model downloads once,
// into models/cohere-transcribe-2.0-nano. No live words: a recording is transcribed when it stops.

final class CohereEngine {
    private static let repo = Repo.cohereTranscribe2NanoCoreml
    /// The model's folder in models/, for Settings to delete.
    static let folder = ParakeetEngine.directory.appendingPathComponent("cohere-transcribe-2.0-nano", isDirectory: true)

    private let pipeline = CoherePipeline()
    private let lock = NSLock()
    private var models: CoherePipeline.LoadedModels?
    private var preparing: Task<Void, Error>? // the setup in progress: a second call joins it

    var isReady: Bool { lock.withLock { models != nil } }
    var isPreparing: Bool { lock.withLock { preparing != nil } }

    /// Downloads the model unless models/ has all of it, loads it, and runs it once on silence so the first
    /// dictation doesn't pay for Core ML's warm-up. Joins and cancels like `ParakeetEngine.prepare`.
    func prepare(progress: @escaping (Double) -> Void) async throws {
        if isReady { return }
        let task = lock.withLock { () -> Task<Void, Error> in
            if let running = preparing, !running.isCancelled { return running }
            let stopping = preparing // cancelled: let it stop first, so two downloads never overlap
            let t = Task {
                _ = await stopping?.result
                try await self.load(progress)
            }
            preparing = t
            return t
        }
        defer { lock.withLock { if preparing == task { preparing = nil } } }
        try await task.value
    }

    /// Stops a setup in progress (best effort, as `ParakeetEngine.cancelPrepare`).
    func cancelPrepare() { lock.withLock { preparing?.cancel() } }

    private func load(_ progress: @escaping (Double) -> Void) async throws {
        let dir = ParakeetEngine.directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = dir.appendingPathComponent(Self.repo.folderName)
        // The 2.0 encoder and decoder that decode right on every Neural Engine (FluidAudio #1242), with the
        // word timestamp head they ship with (~55 MB, unused). FluidAudio reports the download as 0...0.5.
        let models = try await ModelHub.loadWithRecovery(
            Self.repo, directory: dir, requiredFiles: ModelNames.CohereTranscribe.requiredModelsWithWordTimestamps,
            progressHandler: { progress(min(1, $0.fractionCompleted * 2)) }
        ) {
            try await CoherePipeline.loadModels(encoderDir: files, decoderDir: files, vocabDir: files,
                                                model: .transcribe2Nano, wordTimestamps: false)
        }
        try Task.checkCancellation()
        _ = try await pipeline.transcribeLong(audio: [Float](repeating: 0, count: 16000), models: models, language: .english)
        try Task.checkCancellation()
        lock.withLock { self.models = models }
    }

    /// `language` nil: the model detects it (reliable from about 4 s of speech). Clean mode leaves out "uh" and
    /// repeated words, which the model card recommends for dictation. Over 35 s, FluidAudio stitches windows.
    func transcribe(_ samples: [Float], language: CohereAsrConfig.Language?) async throws -> String {
        guard let models = lock.withLock({ models }) else { throw TranscriberError.notReady }
        let result = try await pipeline.transcribeLong(audio: samples, models: models, language: language, transcriptMode: .clean)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Cohere in one language, or detecting it (nil).
struct CohereTranscriber: Transcriber {
    let engine: CohereEngine
    let language: CohereAsrConfig.Language?

    func transcribe(_ samples: [Float]) async throws -> String { try await engine.transcribe(samples, language: language) }
}
