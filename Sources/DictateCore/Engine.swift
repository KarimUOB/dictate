/// The transcriber a dictation uses: an English engine, Arabic, or none ready.
public enum EngineChoice: Equatable, Sendable { case base(Engine), arabic, none }

/// Which transcriber a dictation uses.
public enum EngineSelector {
    /// The preferred engine if it is ready, else the first ready one of Apple, Parakeet and Cohere, else nil.
    /// A download can fail or still be running, and Apple's model can be missing, so a dictation still gets
    /// transcribed by whichever engine works.
    public static func choose(preferred: Engine, parakeetReady: Bool, appleReady: Bool, cohereReady: Bool = false) -> Engine? {
        let ready: [Engine: Bool] = [.parakeet: parakeetReady, .apple: appleReady, .cohere: cohereReady]
        return ([preferred] + [Engine.apple, .parakeet, .cohere]).first { ready[$0] == true }
    }

    /// An Arabic dictation gets the Arabic engine, or none while it isn't ready: Arabic speech never
    /// goes to an English engine. Any other dictation gets `base` (from `choose`).
    public static func chooseForLanguage(arabic: Bool, arabicReady: Bool, base: Engine?) -> EngineChoice {
        if arabic { return arabicReady ? .arabic : .none }
        return base.map { .base($0) } ?? .none
    }
}

/// How long a dictation may spend transcribing before it is dropped: 20 s, or 3 × the audio length if
/// longer. A transcriber that never returns would otherwise hold every later paste behind it.
public func transcribeDeadline(audioSeconds: Double) -> Double { max(20, 3 * audioSeconds) }
