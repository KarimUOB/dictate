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
