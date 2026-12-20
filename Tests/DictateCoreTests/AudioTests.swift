import DictateCore
import Foundation
import Testing

@Suite struct SilenceWatchTests {
    /// The readings in order, each `(level, now)`; the answers.
    private func run(limit: TimeInterval, _ readings: [(Float, TimeInterval)]) -> [Bool] {
        var w = SilenceWatch(now: 0, limit: limit)
        return readings.map { w.expired(level: $0, now: $1) }
    }

    @Test func expiresOnlyAfterTheLimit() {
        #expect(run(limit: 60, [(0, 59), (0, 60)]) == [false, true])
    }

    @Test func aVoiceResetsTheClock() {
        #expect(run(limit: 60, [(0.5, 50), (0, 109), (0, 110)]) == [false, false, true])
    }

    @Test func aLevelExactlyAtTheVoiceLevelIsNotAVoice() {
        #expect(run(limit: 60, [(SilenceWatch.voiceLevel, 60)]) == [true])
        #expect(run(limit: 60, [(SilenceWatch.voiceLevel.nextUp, 60)]) == [false])
    }

    @Test func limitZeroOrLessNeverExpires() {
        #expect(run(limit: 0, [(0, 1_000_000)]) == [false])
        #expect(run(limit: -5, [(0, 1_000_000)]) == [false])
    }
}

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

    /// Room noise: alternating ±0.003, well under the silence peak.
    private func hush(_ n: Int) -> [Float] { (0..<n).map { $0 % 2 == 0 ? 0.003 : -0.003 } }
    /// Quiet speech: a 200 Hz tone at amplitude `a`.
    private func tone(_ n: Int, _ a: Float) -> [Float] {
        (0..<n).map { i in a * Float(sin(2 * Double.pi * 200 * Double(i) / 16000)) }
    }

    @Test func silentChunkNeedsVADAndEnergy() {
        // Frames of 4000 samples: speech in frames 0, 1 and 5, silence in 2–4.
        let p: [Float] = [0.9, 0.9, 0.1, 0.1, 0.1, 0.9]
        // VAD and energy both quiet: silent.
        #expect(Chunker.isSilent(hush(8_000), start: 10_000, speechProb: p, frameSamples: 4000)) // frames 2–4
        #expect(Chunker.isSilent(hush(12_000), start: 8_000, speechProb: p, frameSamples: 4000)) // exactly frames 2–4
        // A frame with speech in it: not silent, however quiet the audio.
        #expect(!Chunker.isSilent(hush(12_000), start: 6_000, speechProb: p, frameSamples: 4000)) // touches frame 1
        #expect(!Chunker.isSilent(hush(10_001), start: 10_000, speechProb: p, frameSamples: 4000)) // touches frame 5
    }

    @Test func quietSpeechVADMissedIsNotSilent() {
        // VAD scores every frame low, but the audio has quiet speech in it: transcribe it.
        let p = [Float](repeating: 0.2, count: 20)
        #expect(!Chunker.isSilent(tone(64_000, 0.05), start: 0, speechProb: p, frameSamples: 4000))
        // A few quiet words in a long pause still count.
        let brief = hush(30_000) + tone(4_000, 0.05) + hush(30_000)
        #expect(!Chunker.isSilent(brief, start: 0, speechProb: p, frameSamples: 4000))
        #expect(Chunker.silencePeak < 0.05)
    }

    @Test func unknownIsNotSilent() {
        let p: [Float] = [0.1, 0.1]
        // No VAD frames yet for the chunk (or only some of them): unknown, so it is transcribed.
        #expect(!Chunker.isSilent(hush(4_000), start: 8_000, speechProb: p, frameSamples: 4000))
        #expect(!Chunker.isSilent(hush(8_000), start: 4_000, speechProb: p, frameSamples: 4000))
        #expect(!Chunker.isSilent(hush(4_000), start: 0, speechProb: [], frameSamples: 4000))
        // An empty chunk has nothing to transcribe.
        #expect(Chunker.isSilent([], start: 4_000, speechProb: p, frameSamples: 4000))
    }

    @Test func thirtySecondsRetranscribesWhole() {
        #expect(FinalText.useChunks(duration: 30) == false)
        #expect(FinalText.useChunks(duration: 30.1) == true)
    }
}
