import Testing
@testable import VersoUI

@Suite("Filters")
struct FilterFitTests {
    @Test func noMenuWhenEverythingFits() {
        let fit = FilterFit(widths: [50, 90, 80], chosen: [], room: 232, menu: 72)
        #expect(fit.visible == [0, 1, 2])
        #expect(fit.hidden.isEmpty && !fit.scrolls)
    }

    @Test func leaveRoomForTheMenuAndKeepEveryChoice() {
        let fit = FilterFit(widths: [50, 180, 70, 80, 85, 95], chosen: [4, 5], room: 404, menu: 72)
        #expect(fit.visible == [0, 2, 4, 5])
        #expect(fit.hidden == [1, 3])
        #expect(!fit.scrolls)
    }

    @Test func evenTooManyChosenLabelsStayOnOneLine() {
        let fit = FilterFit(widths: [50, 220, 230, 80], chosen: [1, 2], room: 404, menu: 72)
        #expect(fit.visible == [0, 1, 2])
        #expect(fit.hidden == [3] && fit.scrolls)
    }
}
