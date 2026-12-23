import Testing
@testable import DictateCore

@Suite struct HangWatchTests {
    @Test func anAnsweringAppIsLeftAlone() {
        var w = HangWatch()
        for _ in 0..<100 { #expect(w.check(answered: true) == .none) }
    }

    @Test func aShortStallDoesNothing() {
        var w = HangWatch()
        #expect(w.check(answered: false) == .none)
        #expect(w.check(answered: true) == .none)
        #expect(w.check(answered: false) == .none) // counting starts again
    }

    @Test func aFreezeFreesTheKeysThenReportsThenRestartsOnceEach() {
        var w = HangWatch()
        let steps = (1...40).map { _ in w.check(answered: false) }
        #expect(steps.filter { $0 != .none } == [.releaseKeys, .report, .restart])
        #expect(steps.firstIndex(of: .releaseKeys) == 1)
        #expect(steps.firstIndex(of: .restart) == 29)
    }

    @Test func comingBackGivesTheKeysBack() {
        var w = HangWatch()
        for _ in 0..<10 { _ = w.check(answered: false) }
        #expect(w.check(answered: true) == .recovered)
        #expect(w.check(answered: true) == .none)
    }
}
