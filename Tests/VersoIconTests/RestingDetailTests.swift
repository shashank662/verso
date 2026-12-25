import CoreGraphics
import Testing
@testable import VersoUI

struct RestingDetailTests {
    @Test func alignedInkStaysSharpThroughTheIdleLoop() throws {
        try inFolder { folder in
            // A 250 pixel figure with room for its breath fits a 259 pixel canvas exactly.
            let source = draw(250, 250, background: rgb(0xffffff)) { pen in
                pen.box(rgb(0x111111), 20, 40, 210, 1)
                pen.box(rgb(0x111111), 20, 205, 210, 1)
            }
            let file = folder.appending(path: "fine.rest.png")
            try SpriteSheet.write([(source, 1)], to: file)
            let idle = try Resting.load(file, size: 129.5, scale: 2, cartoon: false)
            let still = try Resting.load(file, size: 129.5, scale: 2, cartoon: false, drawingsOnly: true)
            let first = Pixels(idle.images[0])
            #expect(first.width == 259 && first.height == 259)
            #expect(first.bytes == Pixels(still.images[0]).bytes)
            #expect(first[129, 49].r <= 18 && first[129, 50].r >= 254)
            #expect(idle.images.allSatisfy { Pixels($0)[129, 214].r <= 18 })
        }
    }

    @Test func fractionalPixelCoverageKeepsALineAndItsTransparency() throws {
        // One column covers two thirds of a screen pixel. It contributes nothing to either neighbour.
        let stripe = draw(48, 48) { $0.box(rgb(0xff0000, 0.75), 15, 0, 1, 48) }
        let fit = Resting.Fit(foot: CGPoint(x: 24, y: 48), at: CGPoint(x: 16, y: 32), height: 48, ratio: 1.5)
        let frames = IconFrames(images: [stripe], durations: [0], scale: 1)
        let result = try #require(Resting.loop(frames, side: 32, scale: 1, fit: fit, drawingsOnly: true))
        let pixels = Pixels(result.images[0]), red = pixels[10, 12]
        #expect((127...128).contains(red.a) && red.r == red.a && red.g == 0 && red.b == 0)
        #expect(pixels[9, 12].a == 0 && pixels[11, 12].a == 0)
    }
}
