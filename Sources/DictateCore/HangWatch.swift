/// Counts the checks (one a second) the main thread hasn't answered. Checks, not clock time: a Mac that slept or
/// an app macOS held back misses no checks, so neither looks like a freeze.
public struct HangWatch: Sendable {
    public enum Step: Equatable, Sendable {
        case none
        case releaseKeys // the event tap is switched off: keystrokes no longer wait for Dictate
        case report      // what the app is stuck in is written down
        case restart     // it isn't coming back
        case recovered   // the main thread answered after `releaseKeys`
    }
    static let releaseAfter = 2, reportAfter = 5, restartAfter = 30
    private var missed = 0

    public init() {}

    public mutating func check(answered: Bool) -> Step {
        if answered {
            defer { missed = 0 }
            return missed >= Self.releaseAfter ? .recovered : .none
        }
        missed += 1
        switch missed {
        case Self.releaseAfter: return .releaseKeys
        case Self.reportAfter: return .report
        case Self.restartAfter: return .restart
        default: return .none
        }
    }
}
