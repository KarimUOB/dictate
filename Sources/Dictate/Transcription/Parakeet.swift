import DictateCore
import FluidAudio
import Foundation

// MARK: - Transcribers

/// Turns a recording (16 kHz mono Float32) into text.
protocol Transcriber {
    func transcribe(_ samples: [Float]) async throws -> String
}

/// Why a transcriber can't run. The log gets the case name only.
enum TranscriberError: Error { case notReady, unknownModel, unsupportedLocale, noAudioFormat, cannotConvertAudio }

// MARK: - Parakeet (FluidAudio, on the Neural Engine). Models are downloaded into appSupport/models/.

final class ParakeetEngine: Transcriber {
    /// The model ids `Settings.parakeetModel` can hold, in the order the A/B harness runs them.
    static let models = ["tdt-v2", "tdt-v3", "unified-en"]
    static let directory = appSupport.appendingPathComponent("models", isDirectory: true)

    /// A model's folder in models/, for Settings to delete; nil for an id that isn't a model.
    static func folder(_ model: String) -> URL? {
        let repo: Repo? = ["tdt-v2": .parakeetV2, "tdt-v3": .parakeetV3, "unified-en": .parakeetUnified][model]
        return repo.map { directory.appendingPathComponent($0.folderName, isDirectory: true) }
    }

    let model: String
    private enum Loaded { case tdt(AsrManager), unified(UnifiedAsrManager) }
    private let lock = NSLock()
    private var loaded: Loaded?
    private var preparing: Task<Void, Error>? // the setup in progress: a second call joins it
    private var ctc: CtcModels?                     // the boosting model, kept while the dictionary has words
    private var boosting: VocabularyBoostingSession? // nil = transcribe without boosting
    private var vadManager: VadManager? // Silero VAD for live words
    private var vadLoading = false

    init(model: String) { self.model = model }

    var isReady: Bool { lock.withLock { loaded != nil } }

    /// Downloads the model into models/ unless it is there already, loads it, and runs it once on
    /// silence so the first dictation doesn't pay for Core ML's warm-up. Throws if any step fails.
    /// A call while another is running waits for that one (one download), and gets no progress. A call
    /// after `cancelPrepare` starts again once the cancelled setup has stopped.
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

    /// Stops a setup in progress (best effort: FluidAudio stops at its next cancellation check, and a
    /// cancelled setup never loads the model). For Apple being chosen, or another model.
    func cancelPrepare() { lock.withLock { preparing?.cancel() } }

    private func load(_ progress: @escaping (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let handler: ProgressHandler = { progress($0.fractionCompleted) }
        let engine: Loaded
        switch model {
        case "tdt-v2", "tdt-v3":
            let (version, repo): (AsrModelVersion, Repo) = model == "tdt-v2" ? (.v2, .parakeetV2) : (.v3, .parakeetV3)
            let models = try await AsrModels.downloadAndLoad(
                to: Self.directory.appendingPathComponent(repo.folderName), version: version, progressHandler: handler)
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            engine = .tdt(manager)
        case "unified-en":
            let manager = UnifiedAsrManager()
            try await manager.loadModels(to: Self.directory, progressHandler: handler)
            engine = .unified(manager)
        default:
            throw TranscriberError.unknownModel
        }
        try Task.checkCancellation()
        _ = try await Self.run(engine, [Float](repeating: 0, count: 16000))
        try Task.checkCancellation()
        lock.withLock { loaded = engine }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let (engine, boosting) = lock.withLock({ loaded.map { ($0, self.boosting) } }) else { throw TranscriberError.notReady }
        return try await Self.run(engine, samples, boosting: boosting)
    }

    // MARK: Live words

    /// Silero VAD, once `loadVAD` has loaded it. Without it a dictation gets no live words and its whole
    /// recording is transcribed at the end.
    var vad: VadManager? { lock.withLock { vadManager } }

    /// Loads Silero VAD (~2 MB, downloaded into models/ the first time) unless it is loaded or loading.
    /// A failure is logged (kind only) and leaves live words off until the next call. Never awaited by a
    /// dictation.
    func loadVAD() async {
        let go = lock.withLock { () -> Bool in
            guard vadManager == nil, !vadLoading else { return false }
            vadLoading = true
            return true
        }
        guard go else { return }
        defer { lock.withLock { vadLoading = false } }
        do {
            let models = try await ModelHub.loadModels(.vad, modelNames: Array(ModelNames.VAD.requiredModels),
                                                       directory: Self.directory)
            guard let model = models[ModelNames.VAD.sileroVadFile] else { throw VadError.modelLoadingFailed }
            let manager = VadManager(vadModel: model)
            lock.withLock { vadManager = manager }
            log("vad ready")
        } catch {
            log("vad prepare failed: \(errorKind(error))")
        }
    }

    // MARK: Dictionary boosting
    // A second, small model (Parakeet CTC 110M, ~100 MB, English) spots the dictionary words in the
    // audio, and a word Parakeet wrote is replaced only when the audio favours the dictionary word.
    // Works the same for all three models: it needs only the transcript, its token timings and the audio.

    /// Dictation thresholds from FluidAudio's docs (#967): the word must win on the audio alone
    /// (`cbw: 0`) and be spelled close to what was heard (`minSimilarity: 0.7`), so correctly heard
    /// words ("Xcode") aren't rewritten into dictionary words.
    static let boostThresholds = VocabularyBoostingSession.Thresholds(cbw: 0, minSimilarity: 0.7)

    /// Boosts these words from now on; an empty list turns boosting off and unloads the CTC model.
    /// Downloads the CTC model into models/ the first time. Throws if it can't be fetched or loaded,
    /// and boosting stays as it was. Calls must not overlap (the app runs them one after another).
    func setBoostTerms(_ terms: [(text: String, aliases: [String])]) async throws {
        guard !terms.isEmpty else {
            lock.withLock { boosting = nil; ctc = nil }
            return
        }
        let models: CtcModels
        if let loaded = lock.withLock({ ctc }) { models = loaded } else {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let variant = CtcModelVariant.ctc110m
            models = try await CtcModels.downloadAndLoad(
                to: Self.directory.appendingPathComponent(variant.repo.folderName), variant: variant)
        }
        let vocabulary = CustomVocabularyContext(terms: terms.map { CustomVocabularyTerm(text: $0.text, aliases: $0.aliases) })
        let session = try await VocabularyBoostingSession(
            vocabulary: vocabulary, ctcModels: models, thresholds: Self.boostThresholds)
        lock.withLock { ctc = models; boosting = session }
    }

    private static func run(_ engine: Loaded, _ samples: [Float],
                            boosting: VocabularyBoostingSession? = nil) async throws -> String {
        // FluidAudio rejects clips under 0.3 s; pad short ones with silence.
        let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: 16000)
        let audio = samples.count < minimum ? samples + [Float](repeating: 0, count: minimum - samples.count) : samples
        var text: String
        let timings: [TokenTiming]
        switch engine {
        case .tdt(let manager):
            var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            let result = try await manager.transcribe(audio, decoderState: &state)
            (text, timings) = (result.text, result.tokenTimings ?? [])
        case .unified(let manager):
            let result = try await manager.transcribeWithTimings(audio)
            (text, timings) = (result.text, result.tokenTimings)
        }
        // rescore returns nil when nothing changed, and on a CTC failure (boosting never breaks a dictation).
        if let boosting, let rescored = await boosting.rescore(text: text, tokenTimings: timings, audioSamples: audio) {
            text = rescored.text
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
