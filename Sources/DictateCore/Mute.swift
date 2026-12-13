/// Written to mute.json before the output is muted for a recording, and removed once it is restored,
/// so a crash or kill -9 mid-recording can be undone at the next launch.
public struct MuteLedger: Codable, Equatable, Sendable {
    public var weMuted: Bool // the output was muted by us and not yet restored
    public var priorMuted: Bool // it was already muted before (by the user)
    public var deviceUID: String? // the output device muted; nil in ledgers from before it was kept

    public init(weMuted: Bool, priorMuted: Bool, deviceUID: String? = nil) {
        self.weMuted = weMuted; self.priorMuted = priorMuted; self.deviceUID = deviceUID
    }

    /// What to unmute at launch.
    public enum Unmute: Equatable, Sendable { case device(uid: String), defaultOutput }

    /// At launch: unmute what? Only if we muted it and the user hadn't: the device the ledger names, or the
    /// default output when it names none. nil = nothing.
    public static func onLaunch(_ l: MuteLedger?) -> Unmute? {
        guard let l, l.weMuted, !l.priorMuted else { return nil }
        return l.deviceUID.map { .device(uid: $0) } ?? .defaultOutput
    }
}

public extension MuteLedger {
    /// Reads `deviceUID` only if present, so older mute.json files still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(weMuted: c.decode(Bool.self, forKey: .weMuted), priorMuted: c.decode(Bool.self, forKey: .priorMuted),
                      deviceUID: c.decodeIfPresent(String.self, forKey: .deviceUID))
    }
}
