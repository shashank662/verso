import AppKit
import SwiftUI
import Testing
@testable import VersoUI

/// Lines that aren't as wide as a number of pixels had notches in them on an ordinary display.
@Suite("Outlines") struct OutlineTests {
    @Test @MainActor func disabledButtonsLookDifferent() throws {
        func picture(_ view: some View) throws -> Data {
            let renderer = ImageRenderer(content: view.environment(\.accent, Accent()).padding(4))
            renderer.scale = 2
            return try #require(renderer.nsImage?.tiffRepresentation)
        }
        let button = Button("Save day") {}
        for style in [QuietButtonStyle(), QuietButtonStyle(tint: Theme.late)] {
            let quiet = button.buttonStyle(style)
            #expect(try picture(quiet) != picture(quiet.disabled(true)))
        }
        let primary = button.buttonStyle(PrimaryButtonStyle())
        #expect(try picture(primary) != picture(primary.disabled(true)))
    }

    @Test func wholePixels() {
        let widths = [0.5, 1, 1.4, 1.5, 2.5]
        #expect(widths.map { whole($0, at: 1) } == [1, 1, 1, 1, 2])
        #expect(widths.map { whole($0, at: 2) } == [0.5, 1, 1.5, 1.5, 2.5])
    }

    @Test @MainActor func oneSharpLine() throws {
        let drawing = ImageRenderer(content: Outline(shape: RoundedRectangle(cornerRadius: 12), color: .black, width: 1.5).frame(width: 80, height: 40))
        for (scale, wide) in [(1.0, 1), (2, 3)] {
            drawing.scale = scale
            let image = try #require(drawing.cgImage), pixels = try #require(SpriteSheet.Pixels(image)), middle = image.height / 2
            // Straight across the left side: the line, and nothing half as strong next to it.
            let line = (0..<6).map { pixels.bytes[(middle * image.width + $0) * 4 + 3] }
            #expect(line.prefix(wide).allSatisfy { $0 > 250 } && line.dropFirst(wide).allSatisfy { $0 < 5 }, "\(scale): \(line)")
        }
    }
}
