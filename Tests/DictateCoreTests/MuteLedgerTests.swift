import DictateCore
import Foundation
import Testing

@Suite struct MuteLedgerTests {
    @Test func restoresAfterCrash() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: true, priorMuted: false)) == true)
    }

    @Test func noUnmuteIfUserHadMuted() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: true, priorMuted: true)) == false)
    }

    @Test func nilLedgerNoAction() {
        #expect(MuteLedger.onLaunch(nil) == false)
    }

    @Test func notMutedByUsNoAction() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: false, priorMuted: false)) == false)
    }

    @Test func roundTripsThroughJSON() throws {
        let l = MuteLedger(weMuted: true, priorMuted: false)
        let back = try JSONDecoder().decode(MuteLedger.self, from: JSONEncoder().encode(l))
        #expect(back.weMuted == true && back.priorMuted == false)
    }
}
