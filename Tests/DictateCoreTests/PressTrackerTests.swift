import DictateCore
import Foundation
import Testing

@Suite struct PressTrackerTests {
    private let key = Trigger.key(code: 2, modifiers: 0x40000 | 0x80000) // ⌃⌥D
    private let mouse4 = Trigger.mouse(button: 3)

    @Test func fnTapToggles() {
        var p = PressTracker()
        #expect(p.down(.fn, at: 0, mode: .both) == []) // fn may still turn out to be a modifier
        #expect(p.up(.fn, at: 0.1) == [.tap])
        #expect(p.down(.fn, at: 1, mode: .both) == [])
        #expect(p.up(.fn, at: 1.1) == [.tap]) // each tap is a toggle: the app stops what the first started
    }

    @Test func fnHoldIsPushToTalk() {
        var p = PressTracker()
        #expect(p.down(.fn, at: 0, mode: .both) == [])
        #expect(p.holdTimerFired(.fn, at: PressTracker.fnHoldDelay) == [.start])
        #expect(p.up(.fn, at: 1) == [.stop])
        // Released within holdThreshold of the start: a tap after all, so the recording stays on (as today).
        _ = p.down(.fn, at: 2, mode: .both)
        #expect(p.holdTimerFired(.fn, at: 2.25) == [.start])
        #expect(p.up(.fn, at: 2.5) == [])
    }

    @Test func fnWithOtherKeyFiresNothing() {
        var p = PressTracker()
        _ = p.down(.fn, at: 0, mode: .both)
        p.otherKeyWhileFnDown()
        #expect(p.holdTimerFired(.fn, at: 0.25) == [])
        #expect(p.up(.fn, at: 0.6) == [])
        _ = p.down(.fn, at: 1, mode: .both)
        p.otherKeyWhileFnDown()
        #expect(p.up(.fn, at: 1.1) == []) // a quick fn+key is not a tap either
        // A key after push-to-talk started doesn't undo it: the release still stops.
        _ = p.down(.fn, at: 2, mode: .both)
        #expect(p.holdTimerFired(.fn, at: 2.25) == [.start])
        p.otherKeyWhileFnDown()
        #expect(p.up(.fn, at: 3) == [.stop])
        p.otherKeyWhileFnDown() // fn up: nothing to mark
        _ = p.down(.fn, at: 4, mode: .both)
        #expect(p.up(.fn, at: 4.1) == [.tap])
    }

    @Test func holdModeIgnoresTap() {
        var p = PressTracker()
        // A key or mouse button starts at once (no speech lost); a tap's release stops it, and the app
        // drops a recording that short (`minRecording`), so a tap never leaves one running.
        #expect(p.down(key, at: 0, mode: .hold) == [.start])
        #expect(p.up(key, at: 0.1) == [.stop])
        #expect(p.down(.fn, at: 1, mode: .hold) == [])
        #expect(p.up(.fn, at: 1.1) == []) // fn waits to know it isn't a modifier, so its tap fires nothing
        // A hold: every release stops, however soon after the start.
        #expect(p.down(mouse4, at: 2, mode: .hold) == [.start])
        #expect(p.holdTimerFired(mouse4, at: 2.3) == [])
        #expect(p.up(mouse4, at: 2.35) == [.stop])
        #expect(p.down(.fn, at: 3, mode: .hold) == [])
        #expect(p.holdTimerFired(.fn, at: 3.25) == [.start])
        #expect(p.up(.fn, at: 3.3) == [.stop])
    }

    @Test func tapModeIgnoresHoldRelease() {
        var p = PressTracker()
        #expect(p.down(key, at: 0, mode: .tap) == [.tap])
        #expect(p.holdTimerFired(key, at: 0.3) == [])
        #expect(p.up(key, at: 2) == [])
        // fn waits to know it isn't a modifier: a release or the hold delay, whichever comes first.
        #expect(p.down(.fn, at: 3, mode: .tap) == [])
        #expect(p.holdTimerFired(.fn, at: 3.25) == [.tap])
        #expect(p.up(.fn, at: 5) == [])
        #expect(p.down(.fn, at: 6, mode: .tap) == [])
        #expect(p.up(.fn, at: 6.1) == [.tap])
    }

    @Test func bothModeHoldThenRelease() {
        var p = PressTracker()
        #expect(p.down(key, at: 0, mode: .both) == [.start]) // at once: no waiting to see which it is
        #expect(p.up(key, at: 1) == [.stop])
        #expect(p.down(key, at: 0, mode: .both) == [.start])
        #expect(p.up(key, at: PressTracker.holdThreshold) == [.stop]) // exactly the threshold is a hold
        #expect(p.down(key, at: 3, mode: .both) == [.start])
        #expect(p.up(key, at: 3.2) == []) // a tap: the recording it started stays on
    }

    @Test func mouseTriggerBoth() {
        var p = PressTracker()
        #expect(p.down(mouse4, at: 0, mode: .both) == [.start])
        #expect(p.up(mouse4, at: 0.1) == [])
        #expect(p.down(mouse4, at: 1, mode: .both) == [.start]) // the app stops the recording: a toggle
        #expect(p.up(mouse4, at: 1.1) == [])
        #expect(p.down(mouse4, at: 2, mode: .both) == [.start])
        #expect(p.holdTimerFired(mouse4, at: 2.3) == [])
        #expect(p.up(mouse4, at: 2.5) == [.stop])
    }

    @Test func repeatsAndStrayEventsFireNothing() {
        var p = PressTracker()
        #expect(p.down(key, at: 0, mode: .both) == [.start])
        #expect(p.down(key, at: 0.5, mode: .both) == []) // autorepeat
        #expect(p.up(key, at: 1) == [.stop])
        #expect(p.up(key, at: 1.1) == [])
        #expect(p.up(mouse4, at: 2) == [])
        #expect(p.holdTimerFired(.fn, at: 3) == []) // fn isn't down
    }

    @Test func pressesAreIndependent() {
        var p = PressTracker()
        _ = p.down(.fn, at: 0, mode: .both)
        #expect(p.down(mouse4, at: 0.1, mode: .both) == [.start]) // a mouse button is not a key: fn stays a tap
        #expect(p.up(mouse4, at: 0.2) == [])
        #expect(p.up(.fn, at: 0.22) == [.tap])
    }

    @Test func holdDelayOnlyWhereATimerDecides() {
        #expect(PressTracker.fnHoldDelay == 0.25)
        #expect(PressTracker.holdThreshold == 0.30)
        #expect(PressTracker.minRecording == 0.25)
        for mode in [PressMode.tap, .hold, .both] {
            #expect(PressTracker.holdDelay(.fn, mode: mode) == PressTracker.fnHoldDelay)
        }
        for mode in [PressMode.tap, .hold, .both] {
            #expect(PressTracker.holdDelay(key, mode: mode) == nil)
            #expect(PressTracker.holdDelay(mouse4, mode: mode) == nil)
        }
    }
}
