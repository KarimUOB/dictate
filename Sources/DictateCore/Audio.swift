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
