/// Written to mute.json before the output is muted for a recording, and removed once it is restored,
/// so a crash or kill -9 mid-recording can be undone at the next launch.
public struct MuteLedger: Codable, Equatable, Sendable {
    public var weMuted: Bool // the output was muted by us and not yet restored
    public var priorMuted: Bool // it was already muted before (by the user)

    public init(weMuted: Bool, priorMuted: Bool) {
        self.weMuted = weMuted; self.priorMuted = priorMuted
    }

    /// At launch: unmute now? Only if we muted it and the user hadn't.
    public static func onLaunch(_ l: MuteLedger?) -> Bool {
        guard let l else { return false }
        return l.weMuted && !l.priorMuted
    }
}
