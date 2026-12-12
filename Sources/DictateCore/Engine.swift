/// The transcriber a dictation uses: an English engine, Arabic, or none ready.
public enum EngineChoice: Equatable, Sendable { case base(Engine), arabic, none }

/// Which transcriber a dictation uses.
public enum EngineSelector {
    /// The preferred engine if it is ready, else the other one if that is ready, else nil.
    /// Parakeet's download can fail or still be running, and Apple's model can be missing,
    /// so a dictation still gets transcribed by whichever engine works.
    public static func choose(preferred: Engine, parakeetReady: Bool, appleReady: Bool) -> Engine? {
        let order: [Engine] = preferred == .parakeet ? [.parakeet, .apple] : [.apple, .parakeet]
        return order.first { $0 == .parakeet ? parakeetReady : appleReady }
    }

    /// An Arabic dictation gets the Arabic engine, or none while it isn't ready: Arabic speech never
    /// goes to an English engine. Any other dictation gets `base` (from `choose`).
    public static func chooseForLanguage(arabic: Bool, arabicReady: Bool, base: Engine?) -> EngineChoice {
        if arabic { return arabicReady ? .arabic : .none }
        return base.map { .base($0) } ?? .none
    }
}
