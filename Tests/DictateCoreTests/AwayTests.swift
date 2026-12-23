import DictateCore
import Testing

@Suite struct AwayTests {
    @Test func fiveMinutesWithTheScreenOnOneWithItOff() {
        #expect(!isAway(idle: 299, screenOff: false, sinceWake: .infinity))
        #expect(isAway(idle: 300, screenOff: false, sinceWake: .infinity))
        #expect(!isAway(idle: 59, screenOff: true, sinceWake: .infinity)) // locked or the lid closed a moment ago
        #expect(isAway(idle: 120, screenOff: true, sinceWake: .infinity)) // on battery the display goes off after two
    }

    @Test func notRightAfterWaking() {
        #expect(!isAway(idle: 8 * 3600, screenOff: true, sinceWake: 5))
        #expect(!isAway(idle: 8 * 3600, screenOff: false, sinceWake: 5))
        #expect(isAway(idle: 8 * 3600, screenOff: true, sinceWake: 60))
    }
}
