/// Which transcriber a dictation uses.
public enum EngineSelector {
    /// The preferred engine if it is ready, else the other one if that is ready, else nil.
    /// Parakeet's download can fail or still be running, and Apple's model can be missing,
    /// so a dictation still gets transcribed by whichever engine works.
    public static func choose(preferred: Engine, parakeetReady: Bool, appleReady: Bool) -> Engine? {
        let order: [Engine] = preferred == .parakeet ? [.parakeet, .apple] : [.apple, .parakeet]
        return order.first { $0 == .parakeet ? parakeetReady : appleReady }
    }
}
