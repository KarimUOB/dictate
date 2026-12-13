import DictateCore
import Testing

@Suite struct AudioTests {
    private func peak(_ s: [Float]) -> Float { s.map(abs).max() ?? 0 }

    /// A short "recording" with the given peak, negative half included.
    private func signal(peak p: Float) -> [Float] { [0, p / 2, -p, p / 4, p, -p / 3] }

    @Test func normalizeRaisesQuietToTarget() {
        // A 0.07 peak needs a gain of 10 to reach 0.7, above the default cap of 8, so the cap is lifted here.
        let out = AudioMath.normalize(signal(peak: 0.07), maxGain: 10)
        #expect(abs(peak(out) - 0.7) < 0.001)
    }

    @Test func normalizeRaisesQuietToTargetWithDefaults() {
        let out = AudioMath.normalize(signal(peak: 0.1)) // gain 7, under the cap
        #expect(abs(peak(out) - 0.7) < 0.001)
    }

    @Test func normalizeKeepsShape() {
        let out = AudioMath.normalize(signal(peak: 0.1))
        #expect(zip(out, signal(peak: 0.1)).allSatisfy { abs($0 - $1 * 7) < 0.0001 })
    }

    @Test func normalizeCapsGain() {
        let out = AudioMath.normalize(signal(peak: 0.01)) // the default cap of 8
        #expect(abs(peak(out) - 0.08) < 0.0001)
    }

    @Test func normalizeLeavesLoudAlone() {
        let s = signal(peak: 0.9)
        #expect(AudioMath.normalize(s) == s)
    }

    @Test func normalizeSilenceUnchanged() {
        let s = [Float](repeating: 0, count: 1600)
        #expect(AudioMath.normalize(s) == s)
    }
}

@Suite struct ChunkerTests {
    /// 0.25 s frames (4000 samples at 16 kHz) keep the expected cut points round.
    private let frame = 0.25
    private func frames(_ seconds: Double, _ p: Float) -> [Float] { Array(repeating: p, count: Int(seconds / 0.25)) }
    private func sample(_ seconds: Double) -> Int { Int(seconds * 16000) }

    @Test func cutsAtSilenceMiddle() {
        // 6 s speech, 1 s pause, 6 s speech: one cut, in the middle of the pause.
        let p = frames(6, 0.9) + frames(1, 0.1) + frames(6, 0.9)
        #expect(Chunker.cutPoints(speechProb: p, frameSec: frame) == [sample(6.5)])
    }

    @Test func trailingPauseCuts() {
        // 6 s speech, then 1 s of silence still running at the end: cut in the middle of what is there so far.
        let p = frames(6, 0.9) + frames(1, 0.1)
        #expect(Chunker.cutPoints(speechProb: p, frameSec: frame) == [sample(6.5)])
        // Under 0.5 s of trailing silence isn't a pause yet.
        #expect(Chunker.cutPoints(speechProb: frames(6, 0.9) + frames(0.25, 0.1), frameSec: frame) == [])
    }

    @Test func noCutBeforeMinChunk() {
        // A pause 2.5 s in is too early for a 4 s minimum; the next one (8.5 s) is far enough from the start.
        let p = frames(2, 0.9) + frames(1, 0.1) + frames(5, 0.9) + frames(1, 0.1) + frames(2, 0.9)
        #expect(Chunker.cutPoints(speechProb: p, frameSec: frame) == [sample(8.5)])
        #expect(Chunker.cutPoints(speechProb: frames(2, 0.9) + frames(1, 0.1) + frames(3, 0.9), frameSec: frame) == [])
    }

    @Test func shortPauseIsNoCut() {
        // 0.25 s of silence is under the 0.5 s a pause needs.
        let p = frames(6, 0.9) + frames(0.25, 0.1) + frames(6, 0.9)
        #expect(Chunker.cutPoints(speechProb: p, frameSec: frame) == [])
    }

    @Test func forcedCutAtMaxChunk() {
        // 25 s without a pause: one cut, at the lowest frame within the 2 s before 20 s (18.0–20.0 s).
        // A lower dip earlier (10 s) is outside that window and ignored.
        var p = frames(25, 0.9)
        p[40] = 0.52 // 10.0–10.25 s
        p[74] = 0.7  // 18.5–18.75 s
        p[76] = 0.6  // 19.0–19.25 s: the lowest in the window
        #expect(Chunker.cutPoints(speechProb: p, frameSec: frame) == [sample(19.125)])
    }

    @Test func noForcedCutAtExactlyMaxChunk() {
        #expect(Chunker.cutPoints(speechProb: frames(20, 0.9), frameSec: frame) == [])
    }

    @Test func silentChunk() {
        // Frames of 4000 samples: speech in frames 0, 1 and 5, silence in 2–4.
        let p: [Float] = [0.9, 0.9, 0.1, 0.1, 0.1, 0.9]
        #expect(Chunker.isSilent(speechProb: p, frameSamples: 4000, start: 10_000, end: 18_000)) // frames 2–4
        #expect(!Chunker.isSilent(speechProb: p, frameSamples: 4000, start: 6_000, end: 18_000)) // touches frame 1
        #expect(!Chunker.isSilent(speechProb: p, frameSamples: 4000, start: 10_000, end: 20_001)) // touches frame 5
        #expect(Chunker.isSilent(speechProb: p, frameSamples: 4000, start: 8_000, end: 20_000)) // exactly frames 2–4
    }

    @Test func thirtySecondsRetranscribesWhole() {
        #expect(FinalText.useChunks(duration: 30) == false)
        #expect(FinalText.useChunks(duration: 30.1) == true)
    }
}
