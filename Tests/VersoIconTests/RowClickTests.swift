import Foundation
import Testing
@testable import VersoUI

@MainActor
struct RowClickTests {
    @Test func eachMouseEventCountsOnce() {
        var clicks = RowClick()
        func press(_ time: Double, _ count: Int) -> Bool {
            clicks.accepts(window: 1, point: .zero, time: time, count: count, interval: 0.5)
        }
        #expect(press(1, 1))
        // Pressed with VoiceOver, while the last mouse event is still that one.
        #expect(press(1, 1))
        #expect(!press(1.1, 2))
        #expect(press(1.1, 2))
        // However late a busy Mac hands them over, the second click of a pair stays the second.
        #expect(press(5, 1))
        #expect(!press(5.2, 2))
        #expect(press(6, 1))
    }

    @Test func onlyAcceptedClicksStartTheInterval() {
        for counts in [[1, 1, 1, 1, 1], [1, 2, 3, 4, 5]] {
            var clicks = RowClick()
            let accepted = counts.enumerated().map { i, count in
                let time = Double(i) * 0.3
                return clicks.accepts(window: 1, point: .zero, time: time, count: count, interval: 0.5)
            }
            #expect(accepted == [true, false, true, false, true])
            #expect(clicks.accepts(window: 2, point: .zero, time: 1.3, count: 1, interval: 0.5) == true)
            #expect(clicks.accepts(window: 2, point: CGPoint(x: 20, y: 0), time: 1.4, count: 1, interval: 0.5) == true)
        }
    }
}
