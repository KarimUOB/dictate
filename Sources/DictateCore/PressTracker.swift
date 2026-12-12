import Foundation

/// What a shortcut press means. `tap`: toggle (start a recording, or stop the one running). `start`: a
/// press that can turn into push-to-talk; it acts like `tap` now, and its `stop` (if one comes) ends the
/// recording it started.
public enum PressEvent: Equatable, Sendable { case start, stop, tap }

/// Turns shortcut presses into `PressEvent`s. The app reports each trigger's down and up, other keys
/// pressed while fn is down, and a hold timer it schedules for `holdDelay(_:mode:)` after a down.
/// - fn waits `fnHoldDelay`, since fn plus another key is a modifier and fires nothing. Released sooner
///   with no other key: a tap. Still down then: a hold.
/// - Other triggers act on the down, except in hold mode, where a press becomes a hold after `holdThreshold`.
/// - both: a press acts at once, and a release `holdThreshold` or more after that is push-to-talk's stop.
///   tap: the press toggles and the release does nothing. hold: taps do nothing, a hold starts at the
///   timer and stops at the release.
/// - A second down while the trigger is down (autorepeat) fires nothing.
public struct PressTracker {
    public static let fnHoldDelay: TimeInterval = 0.25
    public static let holdThreshold: TimeInterval = 0.30
    /// Recordings shorter than this are dropped.
    public static let minRecording: TimeInterval = 0.25

    /// How long after a down the app calls `holdTimerFired`, or nil when no timer is needed.
    public static func holdDelay(_ t: Trigger, mode: PressMode) -> TimeInterval? {
        t == .fn ? fnHoldDelay : mode == .hold ? holdThreshold : nil
    }

    private struct Press {
        let mode: PressMode
        var startedAt: TimeInterval? // when `start` fired
        var acted = false // `start` or `tap` fired
        var fnUsed = false // another key came while fn was down
    }

    private var presses: [Trigger: Press] = [:]

    public init() {}

    public mutating func down(_ t: Trigger, at: TimeInterval, mode: PressMode) -> [PressEvent] {
        guard presses[t] == nil else { return [] }
        var p = Press(mode: mode)
        defer { presses[t] = p }
        guard t != .fn else { return [] }
        switch mode {
        case .tap: p.acted = true; return [.tap]
        case .both: p.acted = true; p.startedAt = at; return [.start]
        case .hold: return []
        }
    }

    public mutating func up(_ t: Trigger, at: TimeInterval) -> [PressEvent] {
        guard let p = presses.removeValue(forKey: t) else { return [] }
        guard p.acted else { return t == .fn && !p.fnUsed && p.mode != .hold ? [.tap] : [] }
        guard let started = p.startedAt else { return [] } // a tap
        return p.mode == .hold || at - started >= Self.holdThreshold ? [.stop] : []
    }

    public mutating func otherKeyWhileFnDown() { presses[.fn]?.fnUsed = true }

    public mutating func holdTimerFired(_ t: Trigger, at: TimeInterval) -> [PressEvent] {
        guard var p = presses[t], !p.acted, !p.fnUsed, t == .fn || p.mode == .hold else { return [] }
        defer { presses[t] = p }
        p.acted = true
        if p.mode == .tap { return [.tap] }
        p.startedAt = at
        return [.start]
    }
}
