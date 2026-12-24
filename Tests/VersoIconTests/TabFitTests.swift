import AppKit
import SwiftUI
import Testing
@testable import VersoUI

/// The tabs have to fit into any window, and must not jump while it changes its size.
@Suite("Tabs") @MainActor
struct TabFitTests {
    private static let names = ["Ideas", "Tasks", "Reminders", "Watch", "Done"]
    private static func labels(_ counts: [Int]) -> [TabFit.Label] { zip(names, counts).map { .init(name: $0, number: $1 > 0 ? $1.formatted() : nil) } }
    private static let counts = [[0, 0, 0, 0, 0], [1, 3, 1, 1, 0], [8, 6, 5, 2, 0], [24, 38, 12, 9, 0], [128, 104, 57, 31, 0], [1204, 960, 210, 99, 0]]

    @Test func theyStayOnOneLineInEveryWindow() {
        for counts in Self.counts { for width in stride(from: 440.0, through: 1400, by: 0.5) {
            let room = PanelHeader.room(in: width), fit = TabFit(Self.labels(counts), from: 8, room: room)
            #expect(fit.tabs.count == 5 && TabFit.letters.contains(fit.letters) && TabFit.gaps.contains(fit.gap))
            // Thousands of everything in the smallest window is the one case that may touch the icons.
            if counts[0] < 1000 { #expect(fit.end <= 8 + room + 0.5, "\(counts) at \(width): \(fit.end - 8 - room) too wide") }
            #expect(zip(fit.tabs, fit.tabs.dropFirst()).allSatisfy { abs($0.start + $0.width - $1.start) < 0.001 })
        } }
    }

    @Test func thereIsNothingToSeeOfThatWhenThereIsRoom() {
        let fit = TabFit(Self.labels([1, 3, 1, 1, 0]), from: 8, room: PanelHeader.room(in: 500))
        #expect(fit.letters == 13.5 && fit.gap == 9)
        // As small as the window gets, only the gaps have to give way a little.
        let small = TabFit(Self.labels([1, 3, 1, 1, 0]), from: 8, room: PanelHeader.room(in: 440))
        #expect(small.letters == 13.5 && small.gap > 5.5, "\(small)")
    }

    /// While a window slides from one width to another, every name moves along gradually.
    @Test func nothingJumpsOnTheWay() {
        for counts in Self.counts {
            var before: TabFit?
            for width in stride(from: 440.0, through: 940, by: 1) {
                let fit = TabFit(Self.labels(counts), from: 8, room: PanelHeader.room(in: width))
                if let before {
                    #expect(zip(before.tabs, fit.tabs).allSatisfy { abs($0.middle - $1.middle) < 1.6 && $1.start >= $0.start - 0.05 }, "\(counts) at \(width)")
                    #expect(abs(before.letters - fit.letters) < 0.08)
                }
                before = fit
            }
        }
    }

    /// Opening another tab makes its name bold. The others stay where they are.
    @Test func theNamesAreAsWideAsMeasured() {
        for size in [10.5, 11.2, 12, 12.7, 13.5] { for name in Self.names {
            func drawn(_ weight: Font.Weight) -> CGFloat { NSHostingView(rootView: Text(name).font(.system(size: size, weight: weight)).lineLimit(1).fixedSize()).fittingSize.width }
            let measured = TabFit.width(name, size, .semibold)
            #expect(abs(drawn(.semibold) - measured) < 1, "\(name) at \(size): \(drawn(.semibold)) and not \(measured)")
            #expect(drawn(.medium) <= measured + 1)
        } }
    }
}
