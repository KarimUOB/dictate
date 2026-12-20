import Foundation

public enum AudioMath {
    /// Raises quiet speech so its loudest sample reaches `targetPeak`, by at most `maxGain` times.
    /// Never turns audio down: loud recordings and silence come back unchanged.
    public static func normalize(_ s: [Float], targetPeak: Float = 0.7, maxGain: Float = 8) -> [Float] {
        let peak = s.reduce(0) { max($0, abs($1)) }
        guard peak > 0 else { return s }
        let gain = min(targetPeak / peak, maxGain)
        guard gain > 1 else { return s }
        return s.map { $0 * gain }
    }
}

/// Tells when a recording has gone `limit` seconds without a voice. `limit` 0 or less: never.
public struct SilenceWatch {
    /// Of the recorder's 0...1 level (about -45 dB): room noise stays under it. A level above it is a voice.
    public static let voiceLevel: Float = 0.12
    private var lastVoice: TimeInterval
    private let limit: TimeInterval

    public init(now: TimeInterval, limit: TimeInterval) { lastVoice = now; self.limit = limit }

    /// Feed every level reading. True once `limit` seconds have passed since the last one above `voiceLevel`.
    public mutating func expired(level: Float, now: TimeInterval) -> Bool {
        if level > Self.voiceLevel { lastVoice = now }
        return limit > 0 && now - lastVoice >= limit
    }
}

/// Where a recording is cut into chunks for live words: at pauses, from Silero VAD's per-frame speech
/// probabilities. Positions are sample indices at 16 kHz, counted from the first frame.
public enum Chunker {
    /// A frame under this speech probability is silence.
    public static let speechThreshold: Float = 0.5
    /// A chunk whose raw samples never go above this (about −34 dBFS) has no speech in it by energy. Peak, not
    /// RMS: a few quiet words in a long pause raise the peak but barely move the RMS.
    public static let silencePeak: Float = 0.02

    /// A pause is `silenceSec` or more of frames under `threshold`; the cut goes in its middle, and only
    /// if the chunk it ends is at least `minChunk` long. A pause still running at the end of `speechProb`
    /// counts (cut in the middle of what is there so far), so words show while the speaker pauses.
    /// A chunk that reaches `maxChunk` without a pause is cut at its lowest-probability frame (its middle)
    /// within the last 2 s before `maxChunk`.
    public static func cutPoints(speechProb: [Float], frameSec: Double, minChunk: Double = 4, maxChunk: Double = 20,
                                 silenceSec: Double = 0.5, threshold: Float = speechThreshold) -> [Int] {
        // Positions in frames; a cut can fall in the middle of one (x.5).
        let eps = 1e-9
        let minF = minChunk / frameSec, maxF = maxChunk / frameSec, silF = silenceSec / frameSec, winF = 2 / frameSec
        var cuts: [Double] = []
        var last = 0.0
        var runStart: Int? // first frame of the pause in progress
        var i = 0
        while i < speechProb.count {
            if Double(i + 1) > last + maxF + eps { // frame i would make the chunk too long
                let lo = max(Int((last + maxF - winF - eps).rounded(.up)), Int((last - eps).rounded(.up)))
                let hi = max(lo, Int((last + maxF + eps).rounded(.down)) - 1)
                let j = (lo...hi).min { speechProb[$0] < speechProb[$1] }!
                last = Double(j) + 0.5
                cuts.append(last)
                runStart = nil
                i = j + 1
                continue
            }
            if speechProb[i] < threshold {
                let start = runStart ?? i
                runStart = start
                let ends = i + 1 == speechProb.count || speechProb[i + 1] >= threshold
                if ends && Double(i + 1 - start) >= silF - eps {
                    let mid = Double(start + i + 1) / 2
                    if mid - last >= minF - eps { last = mid; cuts.append(mid) }
                }
            } else {
                runStart = nil
            }
            i += 1
        }
        return cuts.map { Int(($0 * frameSec * 16000).rounded()) }
    }

    /// Whether a chunk can be left out of the text: every VAD frame it touches is under `threshold` *and* its raw
    /// samples (`chunk`, starting at sample `start`) never pass `silencePeak`. VAD alone isn't enough: it runs on
    /// the raw audio and can miss quiet speech. A chunk without VAD frames for all of it is unknown: not silent.
    /// `speechProb` holds one probability per frame of `frameSamples`, from the recording's start.
    public static func isSilent(_ chunk: [Float], start: Int, speechProb: [Float], frameSamples: Int,
                                threshold: Float = speechThreshold, peak: Float = silencePeak) -> Bool {
        guard !chunk.isEmpty else { return true }
        let lo = start / frameSamples, hi = (start + chunk.count - 1) / frameSamples
        guard hi < speechProb.count else { return false }
        return speechProb[lo...hi].allSatisfy { $0 < threshold } && chunk.allSatisfy { abs($0) <= peak }
    }
}

/// How the final text of a Parakeet dictation is made.
public enum FinalText {
    /// Over 30 s: the live chunks plus the transcribed tail. Up to 30 s: the whole recording again,
    /// which is as fast and sees every word in context.
    public static func useChunks(duration: Double) -> Bool { duration > 30 }
}
