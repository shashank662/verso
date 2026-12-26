import AppKit
import SwiftUI
import Testing
@testable import VersoCore
@testable import VersoUI

/// The tabs have to fit into any window, and must not jump while it changes its size.
@Suite("Tabs") @MainActor
struct TabFitTests {
    private static let names = ["Ideas", "Tasks", "Reminders", "Calendar", "Watch", "Notebook", "Done", "Ask"]
    private static func labels(_ counts: [Int]) -> [TabFit.Label] { zip(names, counts.prefix(3) + [0] + [counts[3], 0] + counts.dropFirst(4)).map { .init(name: $0, number: $1 > 0 ? $1.formatted() : nil) } }
    private static let counts = [[0, 0, 0, 0, 0, 0], [1, 3, 1, 1, 0, 0], [8, 6, 5, 2, 0, 1], [24, 38, 12, 9, 0, 3], [128, 104, 57, 31, 0, 12], [1204, 960, 210, 99, 0, 40]]

    @Test func theyStayOnOneLineInEveryWindow() {
        for counts in Self.counts { for width in stride(from: 440.0, through: 1400, by: 0.5) {
            let room = PanelHeader.room(in: width), fit = TabFit(Self.labels(counts), from: 8, room: room)
            #expect(fit.tabs.count == 8 && TabFit.letters.contains(fit.letters) && TabFit.gaps.contains(fit.gap))
            #expect(fit.end <= 8 + room + 0.5, "\(counts) at \(width): \(fit.end - 8 - room) too wide")
            #expect(zip(fit.tabs, fit.tabs.dropFirst()).allSatisfy { abs($0.start + $0.width - $1.start) < 0.001 })
        } }
    }

    @Test func ordinaryCountsGiveWayBeforeTheOpenTabAndNews() {
        var labels = Self.labels([123, 234, 345, 456, 0, 567])
        labels[1].priority = 1
        labels[4].priority = 2
        labels[7].priority = 2
        for width in 440...600 {
            let tabs = TabFit(labels, from: 8, room: PanelHeader.room(in: CGFloat(width))).tabs
            if tabs[0].hasNumber || tabs[2].hasNumber { #expect(tabs[1].hasNumber) }
            if tabs[1].hasNumber { #expect(tabs[4].hasNumber && tabs[7].hasNumber) }
        }
    }

    @Test func thereIsNothingToSeeOfThatWhenThereIsRoom() {
        let fit = TabFit(Self.labels([1, 3, 1, 1, 0, 0]), from: 8, room: PanelHeader.room(in: 720))
        #expect(fit.letters == 13.5 && fit.gap == 9)
        // As small as the window gets, the letters only have to give way a little.
        let small = TabFit(Self.labels([1, 3, 1, 1, 0, 0]), from: 8, room: PanelHeader.room(in: 440))
        #expect(small.letters >= 11 && small.gap >= 1.5, "\(small)")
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

    // MARK: Another order

    /// Carried slowly from one end to the other and back, a tab changes places with every other one exactly once each way.
    @Test func aCarriedTabTakesEveryPlaceOnce() {
        let names = Self.names, fits = { (order: [String]) in TabFit(order.map { .init(name: $0, number: nil) }, from: 8, room: PanelHeader.room(in: 440)) }
        for name in names {
            for goesRight in [true, false] {
                var order = names.filter { $0 != name }, places: [Int] = []
                order.insert(name, at: goesRight ? 0 : 7)
                let whole = fits(order), width = TabFit.width(name, whole.letters, .semibold) + 2 * whole.gap
                let path = Array(stride(from: 8 + width / 2, through: whole.end - width / 2, by: 0.5))
                for x in goesRight ? path : path.reversed() {
                    order = fits(order).order(order, moving: name, to: x)
                    #expect(order.count == 8 && Set(order) == Set(names))
                    if let place = order.firstIndex(of: name), place != places.last { places.append(place) }
                }
                #expect(places == (goesRight ? [0, 1, 2, 3, 4, 5, 6, 7] : [7, 6, 5, 4, 3, 2, 1, 0]), "\(name): \(places)")
            }
        }
    }

    @Test func aTabThatStaysWhereItIsMovesNothing() {
        let fit = TabFit(Self.labels([1, 3, 1, 1, 0, 0]), from: 8, room: PanelHeader.room(in: 440))
        for (i, name) in Self.names.enumerated() { for shake in stride(from: -6.0, through: 6, by: 1) { #expect(fit.order(Self.names, moving: name, to: fit.tabs[i].middle + shake) == Self.names) } }
        #expect(fit.order(Self.names, moving: "Nobody", to: 100) == Self.names && fit.order(["a"], moving: "a", to: 0) == ["a"])
    }

    /// The thread hangs from whatever is in the hand, wherever that is.
    @Test func placesAndPointsMeanTheSame() {
        let middles: [CGFloat] = [20, 60, 130, 170]
        #expect([0, 20, 40, 60, 95, 130, 170, 500].map { TabFit.place(of: $0, in: middles) } == [0, 0, 0.5, 1, 1.5, 2, 3, 3])
        #expect(TabFit.place(of: 5, in: []) == 0 && TabFit.place(of: 5, in: [9]) == 0 && TabFit.place(of: 50, in: [9]) == 0)
    }

    /// Before there was one size for all of them, every tab had its own. Nobody should have to pull at the window again.
    @Test func oneSizeForAllTabs() throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-size-\(UUID().uuidString)", directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: home.root) }
        try home.prepare()
        let store = try Store(home: home)
        func size() -> CGSize? { Preferences(store: store).panelSize }
        #expect(size() == nil)
        store.set("panel.sizes", #"{"ideas":[440,380],"done":[440,380],"watch":[520,595],"reminders":[440,380],"tasks":[500,380]}"#)
        #expect(size() == CGSize(width: 440, height: 380))
        store.set("panel.sizes", #"{"tasks":[900,700],"watch":[520,595]}"#)
        #expect(size() == CGSize(width: 520, height: 595))
        store.set("panel.sizes", "nonsense")
        #expect(size() == nil)
        let prefs = Preferences(store: store)
        prefs.panelSize = CGSize(width: 600, height: 500)
        prefs.flush()
        #expect(size() == CGSize(width: 600, height: 500))
    }

    /// Opening another tab makes its name bold. The others stay where they are.
    @Test func theNamesAreAsWideAsMeasured() {
        for size in [10.5, 11.2, 12, 12.7, 13.5] { for name in Self.names {
            func drawn(_ weight: Font.Weight) -> CGFloat { NSHostingView(rootView: Text(name).font(.system(size: size, weight: weight)).lineLimit(1).fixedSize()).fittingSize.width }
            let measured = TabFit.width(name, size, .semibold)
            // The view is rounded up to whole points on some displays.
            #expect(abs(drawn(.semibold) - measured) < 1.5, "\(name) at \(size): \(drawn(.semibold)) and not \(measured)")
            #expect(drawn(.medium) <= measured + 1.5)
        } }
    }
}
