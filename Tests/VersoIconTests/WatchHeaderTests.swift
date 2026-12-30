import AppKit
import SwiftUI
import Testing
@testable import VersoUI

@Suite("The pages of Watch") @MainActor
struct WatchHeaderTests {
    /// 440 points, less the gutter on both sides.
    @Test func theHeaderFitsWithLargeNumbers() {
        func width(_ view: some View) -> CGFloat { NSHostingView(rootView: view).fittingSize.width }
        let pages = [("Watching", 1234, false), ("Alerts", 123, true), ("This Mac", 0, false)]
        func row(_ side: CGFloat, @ViewBuilder _ buttons: () -> some View) -> some View { HStack(spacing: 6) { PageSwitch(pages: pages, selected: 0, side: side) { _ in }; buttons() } }
        let room = Preferences.smallestPanel.width - 2 * Theme.gutter
        let words = width(row(6) { Button("Watch something") {}.buttonStyle(PrimaryButtonStyle(side: 9)) })
        #expect(words <= room, "in words on its own page: \(words) of \(room)")
        #expect(width(row(6) { Button("Clear") {}.buttonStyle(QuietButtonStyle(side: 9)); Button {} label: { Image(systemName: "pencil") }.buttonStyle(PrimaryButtonStyle(side: 9)) }) <= room)
    }
}
