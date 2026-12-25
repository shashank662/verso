import Foundation
import Testing
@testable import VersoUI

@MainActor
struct RowClickTests {
    @Test func onlyFreshMouseEventsCount() {
        var clicks = RowClick()
        func press(_ time: Double, _ count: Int, now: Double) -> Bool {
            clicks.accepts(window: 1, point: .zero, time: time, count: count, now: now, interval: 0.5)
        }
        #expect(press(1, 1, now: 1))
        #expect(press(1, 1, now: 1.01))
        #expect(!press(1.1, 2, now: 1.1))
        #expect(press(1.1, 2, now: 1.12))
        #expect(press(1.2, 3, now: 3))
        #expect(press(1.2, 3, now: 4))
        // Deleting took a moment, so the second click of the pair is only handled half a second later.
        #expect(press(5, 1, now: 5.4))
        #expect(!press(5.2, 2, now: 5.7))
    }

    @Test func onlyAcceptedClicksStartTheInterval() {
        for counts in [[1, 1, 1, 1, 1], [1, 2, 3, 4, 5]] {
            var clicks = RowClick()
            let accepted = counts.enumerated().map { i, count in
                let time = Double(i) * 0.3
                return clicks.accepts(window: 1, point: .zero, time: time, count: count, now: time, interval: 0.5)
            }
            #expect(accepted == [true, false, true, false, true])
            #expect(clicks.accepts(window: 2, point: .zero, time: 1.3, count: 1, now: 1.3, interval: 0.5) == true)
            #expect(clicks.accepts(window: 2, point: CGPoint(x: 20, y: 0), time: 1.4, count: 1, now: 1.4, interval: 0.5) == true)
        }
    }
}
