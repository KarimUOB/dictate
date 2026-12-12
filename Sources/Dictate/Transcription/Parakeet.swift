import FluidAudio
import Foundation

// MARK: - Transcribers

/// Turns a recording (16 kHz mono Float32) into text.
protocol Transcriber {
    func transcribe(_ samples: [Float]) async throws -> String
}

/// Why a transcriber can't run. The log gets the case name only.
enum TranscriberError: Error { case notReady, unknownModel, noAudioFormat, cannotConvertAudio }

// MARK: - Parakeet (FluidAudio, on the Neural Engine). Models are downloaded into appSupport/models/.

final class ParakeetEngine: Transcriber {
    /// The model ids `Settings.parakeetModel` can hold, in the order the A/B harness runs them.
    static let models = ["tdt-v2", "tdt-v3", "unified-en"]
    static let directory = appSupport.appendingPathComponent("models", isDirectory: true)

    let model: String
    private enum Loaded { case tdt(AsrManager), unified(UnifiedAsrManager) }
    private let lock = NSLock()
    private var loaded: Loaded?

    init(model: String) { self.model = model }

    var isReady: Bool { lock.withLock { loaded != nil } }

    /// Downloads the model into models/ unless it is there already, loads it, and runs it once on
    /// silence so the first dictation doesn't pay for Core ML's warm-up. Throws if any step fails.
    func prepare(progress: @escaping (Double) -> Void) async throws {
        if isReady { return }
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
        _ = try await Self.run(engine, [Float](repeating: 0, count: 16000))
        lock.withLock { loaded = engine }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let engine = lock.withLock({ loaded }) else { throw TranscriberError.notReady }
        return try await Self.run(engine, samples)
    }

    private static func run(_ engine: Loaded, _ samples: [Float]) async throws -> String {
        // FluidAudio rejects clips under 0.3 s; pad short ones with silence.
        let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: 16000)
        let audio = samples.count < minimum ? samples + [Float](repeating: 0, count: minimum - samples.count) : samples
        let text: String
        switch engine {
        case .tdt(let manager):
            var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            text = try await manager.transcribe(audio, decoderState: &state).text
        case .unified(let manager):
            text = try await manager.transcribe(audio)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
