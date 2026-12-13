import DictateCore
import FluidAudio
import Foundation

// MARK: - Live words (Parakeet only; spec §1 "Long dictations and the pill")

/// One Parakeet dictation's live words. About once a second it runs Silero VAD on the audio recorded since
/// the last pass, cuts finished chunks at pauses (`Chunker`) and transcribes each chunk, in order, off the
/// main thread; `onText` gets all the words so far after each one. Recording never waits for any of it.
/// At the end, `finish` gives the chunks plus the transcribed tail, for recordings over 30 s (`FinalText`).
/// Each chunk is boosted (quiet speech) and dictionary-boosted the same way a whole recording is; a chunk
/// that is silent by VAD and by energy (a long pause) isn't transcribed, so boosted silence can't turn into words.
actor LiveWords {
    private static let frame = VadManager.chunkSize // 4096 samples = 256 ms, Silero's frame
    private static let frameSec = Double(frame) / 16000

    private let recorder: Recorder
    private let session: Int // the recording's session in `recorder`
    private let engine: ParakeetEngine
    private let vad: VadManager
    private let boost: Bool // "boost quiet speech" at recording start
    private let onText: @MainActor @Sendable (String) -> Void

    private var loop: Task<Void, Never>?
    private var stopped = false
    private var stream = VadStreamState.initial()
    private var probs: [Float] = [] // speech probability per frame, from the recording's start
    private var read = 0            // samples copied from the recorder so far
    private var cut = 0             // where the last chunk ended (samples)
    private var pending: [Float] = [] // samples `cut..<read`: read, not yet in a chunk
    private var texts: [String] = [] // each chunk's transcript, in order
    private var failed = false       // a chunk or VAD failed: the caller transcribes the whole recording
    private var chain: Task<Void, Never>? // the chunk transcriptions, one after another

    init(recorder: Recorder, session: Int, engine: ParakeetEngine, vad: VadManager, boost: Bool,
         onText: @escaping @MainActor @Sendable (String) -> Void) {
        self.recorder = recorder
        self.session = session
        self.engine = engine
        self.vad = vad
        self.boost = boost
        self.onText = onText
    }

    func start() {
        guard loop == nil, !stopped else { return }
        loop = Task.detached(priority: .userInitiated) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                await self.pass()
            }
        }
    }

    /// Stops reading and cutting (the recording stopped, or the dictation ended). Chunks already cut still
    /// finish transcribing.
    func stop() async {
        stopped = true
        loop?.cancel()
        await loop?.value
    }

    /// The dictation's text: every chunk, then `audio` from the last cut on, transcribed now. `audio` is the
    /// whole recording as it is transcribed whole (boosted when that setting is on), so the tail gets the
    /// recording's gain, not its own. nil when a chunk or VAD failed (the caller then transcribes the whole
    /// recording). Throws if the tail's transcription fails.
    func finish(_ audio: [Float]) async throws -> String? {
        await stop()
        await chain?.value
        guard !failed else { return nil }
        var parts = texts
        if cut < audio.count { parts.append(try await engine.transcribe(Array(audio[cut...]))) }
        log("live words: \(texts.count) chunks + tail")
        return Self.joined(parts)
    }

    /// One pass: VAD over the new whole frames, then a chunk for each new cut.
    private func pass() async {
        guard !stopped, !failed else { return }
        let new = recorder.samples(from: read, session: session)
        read += new.count
        pending += new
        while probs.count * Self.frame + Self.frame <= read {
            let start = probs.count * Self.frame - cut // the frame's place in `pending`
            do {
                let result = try await vad.processStreamingChunk(Array(pending[start..<start + Self.frame]), state: stream)
                guard !stopped else { return } // stopped meanwhile: the caller has the cut it will use
                stream = result.state
                probs.append(result.probability)
            } catch {
                log("live vad failed: \(errorKind(error))")
                failed = true
                return
            }
        }
        let first = (cut + Self.frame - 1) / Self.frame // the first whole frame after the last cut
        guard first < probs.count else { return }
        for c in Chunker.cutPoints(speechProb: Array(probs[first...]), frameSec: Self.frameSec) {
            let end = first * Self.frame + c
            guard end > cut else { continue }
            let chunk = Array(pending[..<(end - cut)])
            pending.removeFirst(end - cut)
            let silent = Chunker.isSilent(chunk, start: cut, speechProb: probs, frameSamples: Self.frame)
            cut = end
            if silent { log(String(format: "live chunk skipped (silent, %.1fs)", Double(chunk.count) / 16000)) } else { enqueue(chunk) }
        }
    }

    private func enqueue(_ chunk: [Float]) {
        let previous = chain
        chain = Task {
            await previous?.value
            await self.transcribe(chunk)
        }
    }

    private func transcribe(_ chunk: [Float]) async {
        guard !failed else { return }
        let t0 = Date()
        do {
            texts.append(try await engine.transcribe(boost ? AudioMath.normalize(chunk) : chunk))
            log(String(format: "live chunk %.2fs for %.1fs audio", Date().timeIntervalSince(t0), Double(chunk.count) / 16000))
            let text = Self.joined(texts)
            await onText(text)
        } catch {
            log("live chunk failed: \(errorKind(error))")
            failed = true
        }
    }

    private static func joined(_ parts: [String]) -> String { parts.filter { !$0.isEmpty }.joined(separator: " ") }
}
