import DictateCore
import Foundation
import Testing

@Suite struct MuteLedgerTests {
    @Test func restoresTheDeviceItMutedAfterACrash() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: true, priorMuted: false, deviceUID: "BuiltInSpeakerDevice")) == .device(uid: "BuiltInSpeakerDevice"))
    }

    @Test func ledgerWithoutADeviceRestoresTheDefaultOutput() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: true, priorMuted: false)) == .defaultOutput)
    }

    @Test func noUnmuteIfUserHadMuted() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: true, priorMuted: true, deviceUID: "x")) == nil)
    }

    @Test func nilLedgerNoAction() {
        #expect(MuteLedger.onLaunch(nil) == nil)
    }

    @Test func notMutedByUsNoAction() {
        #expect(MuteLedger.onLaunch(MuteLedger(weMuted: false, priorMuted: false, deviceUID: "x")) == nil)
    }

    @Test func roundTripsThroughJSON() throws {
        let l = MuteLedger(weMuted: true, priorMuted: false, deviceUID: "usb-1")
        #expect(try JSONDecoder().decode(MuteLedger.self, from: JSONEncoder().encode(l)) == l)
    }

    @Test func readsALedgerFromBeforeTheDeviceWasKept() throws {
        let l = try JSONDecoder().decode(MuteLedger.self, from: Data(#"{"weMuted":true,"priorMuted":false}"#.utf8))
        #expect(l == MuteLedger(weMuted: true, priorMuted: false))
        #expect(l.deviceUID == nil)
    }
}
