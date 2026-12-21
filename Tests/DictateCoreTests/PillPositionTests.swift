import Foundation
import Testing
@testable import DictateCore

@Suite struct PillPositionTests {
    @Test(arguments: [
        (0.1, 0.1, PillPosition.topLeft), (0.5, 0.1, .top), (0.9, 0.1, .topRight),
        (0.1, 0.5, .left), (0.9, 0.5, .right),
        (0.1, 0.9, .bottomLeft), (0.5, 0.9, .bottom), (0.9, 0.9, .bottomRight),
        // the dead centre is no spot: the axis further from the middle goes to its edge
        (0.5, 0.45, .top), (0.5, 0.55, .bottom), (0.4, 0.5, .left), (0.6, 0.5, .right),
        (0.45, 0.55, .bottom), (0.45, 0.4, .top),
    ])
    func nearestSpot(x: Double, y: Double, spot: PillPosition) {
        #expect(PillPosition.nearest(x: x, y: y) == spot)
    }

    @Test func unitRoundTrips() {
        for p in PillPosition.allCases where p != .auto {
            #expect(PillPosition.nearest(x: p.unit.x, y: p.unit.y) == p, "\(p)")
        }
    }

    @Test func oldSettingValueStillDecodes() throws {
        let p = try JSONDecoder().decode(PillPosition.self, from: Data(#""bottom""#.utf8))
        #expect(p == .bottom)
    }
}
