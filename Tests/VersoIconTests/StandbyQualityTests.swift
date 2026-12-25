import AppKit
import Testing
@testable import VersoUI

struct StandbyQualityTests {
    @Test(arguments: [CGFloat(44), 100.196875, 160])
    func standingPicturesMatchTheResolutionOfTheMotionHelper(size: CGFloat) throws {
        try inFolder { folder in
            let source = draw(420, 420) { $0.disc(rgb(0x6146aa), 210, 210, 176) }
            for name in ["still.png", "idle.rest.png"] {
                let url = folder.appending(path: name)
                try png(source).write(to: url)
                let picture = try Controller.standby(url, size: size, background: .keep, cartoon: false)
                #expect(picture.isResting == (name == "idle.rest.png"))
                #expect(picture.frames.scale == 2)
                let side = Int((size * 2).rounded())
                #expect(picture.frames.images.allSatisfy { max($0.width, $0.height) == side })
                #expect(abs(picture.frames.pointSize.width - size) <= 0.25)
                if picture.isResting {
                    let helper = try Resting.load(url, size: size, scale: 2, cartoon: false, drawingsOnly: true)
                    #expect(IconView.stance(of: picture.frames, at: size) == IconView.stance(of: helper, at: size))
                }
            }
        }
    }

    private final class DisplayWindow: NSWindow {
        var density: CGFloat = 1
        override var backingScaleFactor: CGFloat { density }
    }

    @MainActor @Test func changingScreensKeepsTheFullPictureAndTheSameFeet() {
        let view = IconView(size: 100.196875)
        let window = DisplayWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        let image = draw(200, 200) { $0.disc(rgb(0x123456), 100, 100, 84) }
        view.show(IconFrames(images: [image], durations: [0], scale: 2))
        let stance = view.stance
        #expect(view.art.contentsScale == 2)
        for density: CGFloat in [2, 1] {
            window.density = density
            view.viewDidChangeBackingProperties()
            #expect(view.art.contentsScale == 2)
            #expect((view.art.contents as AnyObject?) === image)
            #expect(view.stance == stance)
        }
    }
}
