import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import Testing
@testable import VersoUI

private let red = 0xE02020, green = 0x20B040, blue = 0x2040E0

private func plain(_ colour: Int, _ width: Int = 80, _ height: Int = 60) -> CGImage { draw(width, height, background: rgb(colour)) }

@Suite("Formats") struct FormatTests {
    @Test("Animations keep their frames, colours and delays", arguments: ["com.compuserve.gif", "public.png", "public.heics"])
    func animations(type: String) throws {
        // ImageIO writes HEICS files whose last delay is the same as the one before.
        let delays = type == "public.heics" ? [0.1, 0.25, 0.25] : [0.1, 0.25, 0.5]
        let icon = try load(encode([plain(red), plain(green), plain(blue)], as: type, delays: delays))
        expectSound(icon)
        #expect(icon.isAnimated)
        #expect(zip(icon.durations, delays).allSatisfy { abs($0 - $1) < 0.011 }, "\(icon.durations)")
        #expect(abs(icon.length - delays.reduce(0, +)) < 0.02)
        for (image, colour) in zip(icon.images, [red, green, blue]) { #expect(Pixels(image).at(0.5, 0.5).isNear(colour)) }
    }

    @Test func animatedWebP() throws {
        let icon = try load(webp([red, green, blue], delays: [100, 40, 500]))
        #expect(icon.durations.map { ($0 * 1000).rounded() } == [100, 40, 500])
        for (image, colour) in zip(icon.images, [red, green, blue]) { #expect(Pixels(image).at(0.5, 0.5).isNear(colour, within: 3)) }
    }

    @Test func animatedAVIF() throws {
        let icon = try load(avifAnimation)
        #expect(icon.durations.map { ($0 * 100).rounded() / 100 } == [0.2, 0.2, 0.2])
        #expect(icon.pointSize == CGSize(width: 72, height: 54))
        for (image, colour) in zip(icon.images, [0xFF0000, 0x00FF00, 0x0000FF]) { #expect(Pixels(image).at(0.5, 0.5).isNear(colour, within: 40)) }
    }

    @Test("Stills", arguments: ["public.png", "public.jpeg", "public.heic", "public.tiff", "public.avif", "com.microsoft.bmp", "com.apple.icns", "com.microsoft.ico"])
    func stills(type: String) throws {
        let icon = try load(encode([draw(128, 128, background: rgb(green)) { $0.box(rgb(blue), 0, 0, 64, 128) }], as: type), scale: 2)
        expectSound(icon)
        #expect(!icon.isAnimated && icon.length == 0 && icon.animation() == nil)
        #expect(icon.pointSize == CGSize(width: 72, height: 72))
        #expect(Pixels(icon.images[0]).at(0.2, 0.5).isNear(blue) && Pixels(icon.images[0]).at(0.8, 0.5).isNear(green))
    }

    @Test func stillJPEGXL() throws {
        #expect(try load(jpegXL).pointSize == CGSize(width: 36, height: 72))
    }

    @Test("Drawings are sharp and work off the main thread") func vectors() async throws {
        let drawings = [svg, pdf { $0.box(rgb(0x7A4BE0), 20, 20, 160, 60) }]
        for drawing in drawings {
            let icon = try await Task.detached { try load(drawing, size: 160, scale: 2) }.value
            // The empty margin is gone: 160 by 60 is left of 200 by 100.
            #expect(icon.pointSize == CGSize(width: 160, height: 60))
            #expect(Pixels(icon.images[0]).at(0.8, 0.5).isNear(0x7A4BE0, within: 12))
            // Sharp means that the edge takes no more than a pixel or two.
            #expect(Pixels(icon.images[0])[2, 60].a > 250)
        }
    }

    @Test func olderDrawingsHaveThumbnails() throws {
        try inFolder { folder in
            for (ext, data) in [("svg", svg), ("pdf", pdf { $0.box(rgb(0x7A4BE0), 20, 20, 160, 60) })] {
                let url = folder.appending(path: "a.\(ext)")
                try data.write(to: url)
                let image = try #require(IconLoader.thumbnail(url, side: 88))
                #expect(image.width == 88 && image.height == 44)
                #expect(Pixels(image).at(0.5, 0.5).isNear(0x7A4BE0, within: 12))
            }
        }
    }

    @Test func tinyFramesStillHaveALimit() throws {
        try inFolder { folder in
            let url = folder.appending(path: "long.gif")
            for count in [3_000, 3_001, 100_000] {
                try hollowGIF(width: 1, height: 1, frames: count).write(to: url)
                if count == 3_000 { #expect(try IconLoader.read(url).delays.count == count) }
                else { #expect(throws: IconProblem.tooLarge) { _ = try IconLoader.read(url) } }
            }
        }
    }

    @Test func cancellingALoadReachesItsDecoder() async {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let request = Task {
            await IconLoader.decode {
                signal.yield(())
                // Being cancelled ends this at once. On a busy Mac that can come late.
                try? await Task.sleep(for: .seconds(60))
                return Task.isCancelled
            }
        }
        var next = started.makeAsyncIterator()
        _ = await next.next()
        request.cancel()
        #expect(await request.value)
    }

    @Test func cancelledAnimationsStopReading() async {
        let gif = hollowGIF(width: 1, height: 1, frames: 3_000)
        await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(throws: CancellationError.self) { try load(gif) }
        }.value
    }

    @Test("Pages of a document and sizes of an icon are not an animation") func manyPictures() throws {
        let pages = try load(encode([plain(red), plain(green)], as: "public.tiff"))
        #expect(!pages.isAnimated && Pixels(pages.images[0]).at(0.5, 0.5).isNear(red))
        let sizes = try load(encode([16, 32, 128].map { draw($0, $0, background: rgb($0 == 128 ? blue : red)) }, as: "com.apple.icns"))
        #expect(!sizes.isAnimated && Pixels(sizes.images[0]).at(0.5, 0.5).isNear(blue), "the largest should be used")
    }

    @Test("Photos taken sideways are turned upright") func orientation() throws {
        let sideways = draw(80, 40, background: rgb(green)) { $0.box(rgb(blue), 0, 0, 20, 40) }
        let icon = try load(encode([sideways], as: "public.jpeg", orientation: 6))
        #expect(icon.pointSize == CGSize(width: 36, height: 72))
        #expect(Pixels(icon.images[0]).at(0.5, 0.08).isNear(blue) && Pixels(icon.images[0]).at(0.5, 0.8).isNear(green))
    }

    @Test("Wide colours survive") func wideColour() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: p3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: p3, components: [0, 1, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let icon = try load(png(context.makeImage()!))
        #expect(icon.images[0].colorSpace?.name == CGColorSpace.displayP3)
    }
}

@Suite("Size and trimming") struct SizeTests {
    @Test("The longest side becomes the size", arguments: [(500, 500), (400, 100), (100, 400), (12, 9), (3000, 20)])
    func longestSide(width: Int, height: Int) throws {
        for (size, scale) in [(72.0, 2.0), (48, 1), (160, 2)] {
            let icon = try load(png(plain(green, width, height)), size: size, scale: scale), longest = max(width, height)
            #expect(Double(max(icon.pointSize.width, icon.pointSize.height)) == size)
            #expect(icon.images[0].width == Int(max(1, (Double(width) / Double(longest) * size * scale).rounded())))
            #expect(icon.images[0].height == Int(max(1, (Double(height) / Double(longest) * size * scale).rounded())))
        }
    }

    @Test("Solid pictures stay solid up to the edge") func solid() throws {
        for image in [plain(red, 301, 173), plain(red, 20, 20)] {
            #expect(Pixels(try load(png(image), scale: 2).images[0]).all.allSatisfy { $0.isNear(red, within: 2) })
        }
    }

    @Test("Empty margins go, by what all frames need together") func margins() throws {
        // A dot that moves right and down inside a much larger, empty picture.
        let frames = (0..<4).map { step in draw(400, 400) { $0.disc(rgb(red), 120 + Double(step) * 40, 160 + Double(step) * 10, 20) } }
        let icon = try load(gif(frames, [0.1, 0.1, 0.1, 0.1]), size: 80, scale: 2)
        // Together they cover 100...260 by 140...210.
        #expect(icon.pointSize.width == 80 && abs(icon.pointSize.height - 35) <= 1)
        let places = icon.images.compactMap { Pixels($0).visible }
        try #require(places.count == 4)
        #expect(places[0].left <= 1 && places[0].top <= 1, "the first dot touches the top left")
        #expect(places[3].right >= icon.images[0].width - 2 && places[3].bottom >= icon.images[0].height - 2, "the last one the bottom right")
        for (one, next) in zip(places, places.dropFirst()) { #expect(abs(next.left - one.left - 40) <= 2 && abs(next.top - one.top - 10) <= 2, "no jitter") }
    }

    @Test("A picture with nothing to see is refused") func blank() throws {
        #expect(throws: IconProblem.unreadable) { try load(png(draw(50, 50))) }
        #expect(throws: IconProblem.unreadable) { try load(gif([draw(50, 50), draw(50, 50)], [0.1, 0.1])) }
        #expect(throws: IconProblem.unreadable) { try load(Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"></svg>"#.utf8)) }
    }

    @Test("Endless sizes are limited") func endless() throws {
        for size in [CGFloat.infinity, 1e12, 5000] {
            let icon = try load(png(plain(red)), size: size)
            expectSound(icon)
            #expect(icon.images[0].width <= 2048)
        }
    }

    @Test("Nonsense sizes don't crash", arguments: [0, 0.5, 2, 5, -5, .nan, .infinity] as [CGFloat]) func nonsense(size: CGFloat) throws {
        let subject = try png(draw(60, 60, background: rgb(0xFFFFFF)) { $0.disc(rgb(red), 30, 30, 20) })
        for scale in [2, 0, .nan] as [CGFloat] {
            for (background, cartoon) in [(IconBackground.keep, false), (.remove, true), (.circle, true)] {
                let icon = try load(subject, size: min(size, 400), scale: scale, background: background, cartoon: cartoon)
                expectSound(icon)
                #expect(icon.pointSize.width.isFinite && icon.pointSize.width > 0)
            }
        }
    }
}

@Suite("Timing") struct TimingTests {
    /// One picture per frame, all different.
    private func frames(_ count: Int, _ side: Int = 40) -> [CGImage] {
        (0..<count).map { index in draw(side, side, background: rgb(0x203040)) { $0.box(rgb(0xFFCC00), Double(index % side), Double(index / side), 2, Double(side)) } }
    }

    @Test("Delays follow browsers") func delays() throws {
        #expect(try load(gif(frames(5), [0, 0.01, 0.02, 0.05, 0.3])).durations.map { ($0 * 1000).rounded() } == [100, 100, 20, 50, 300])
        // APNG stores 0.02 a hair below, which must not turn it into 0.1. WebP can do 60 frames a second, which GIF can't.
        #expect(try load(encode(frames(3), as: "public.png", delays: [0.005, 0.02, 0.04])).durations.map { ($0 * 1000).rounded() } == [100, 20, 40])
        #expect(try load(webp([red, green, blue], delays: [0, 10, 17])).durations.map { ($0 * 1000).rounded() } == [100, 100, 17])
    }

    @Test("Repeated frames are merged") func merging() throws {
        let (a, b) = (plain(red), plain(blue))
        let icon = try load(gif([a, a, b, b, b, a], [0.1, 0.2, 0.1, 0.1, 0.1, 0.4]))
        #expect(icon.durations.map { ($0 * 10).rounded() } == [3, 3, 4])
        let still = try load(gif([a, a, a], [0.1, 0.1, 0.1]))
        #expect(!still.isAnimated && abs(still.length - 0.3) < 0.001)
    }

    @Test("Long animations lose frames evenly and keep their length") func thinning() throws {
        let icon = try load(gif(frames(200), Array(repeating: 0.03, count: 200)))
        expectSound(icon)
        #expect(icon.images.count == 90 && abs(icon.length - 6) < 0.001)
        #expect(icon.durations.allSatisfy { $0 > 0.05 && $0 < 0.1 }, "two or three frames each")
        // The bar moves on in every frame that is left.
        let places = icon.images.prefix(16).map { image in (0..<image.width).first { Pixels(image)[$0, 5].r > 150 } ?? -1 }
        #expect(places == places.sorted() && Set(places).count > 12)
    }

    @Test("Large animations stay within 16 MB") func memory() throws {
        let icon = try load(gif(frames(60, 60), Array(repeating: 0.05, count: 60)), size: 160, scale: 2)
        expectSound(icon)
        #expect(icon.images.count == 40 && abs(icon.length - 3) < 0.001)
        // A rig's twenty-eight drawings keep every one of them at the largest figure on a Retina screen.
        let rig = try load(gif(frames(28, 400), Array(repeating: 0.04, count: 28)), size: 160, scale: 2)
        #expect(rig.images.count == 28 && abs(rig.length - 1.12) < 0.001)
        #expect(rig.images.allSatisfy { $0.width == 320 } && rig.images.reduce(0) { $0 + $1.bytesPerRow * $1.height } <= IconLoader.maxDecodedBytes)
    }

    @Test func thinKeepsWhatWasLongest() {
        let shots = (0..<10).map { IconShot(index: $0, duration: $0 == 4 ? 2 : 0.1) }
        let few = IconLoader.thin(shots, to: 3)
        #expect(few.map(\.index) == [0, 4, 6])
        #expect(abs(few.reduce(0) { $0 + $1.duration } - 2.9) < 1e-9)
        #expect(IconLoader.thin(shots, to: 10).map(\.index) == Array(0..<10))
        #expect(IconLoader.thin([], to: 5).isEmpty)
    }

    @Test("The animation plays every frame for its time, forever") func animation() throws {
        let icon = try load(gif([plain(red), plain(green), plain(blue)], [0.1, 0.2, 0.7]))
        let animation = try #require(icon.animation())
        #expect(animation.keyPath == "contents" && animation.calculationMode == .discrete && animation.values?.count == 3)
        #expect(animation.repeatCount == .infinity && !animation.isRemovedOnCompletion && abs(animation.duration - 1) < 1e-6)
        let times = try #require(animation.keyTimes).map(\.doubleValue)
        #expect(zip(times, [0, 0.1, 0.3, 1]).allSatisfy { abs($0 - $1) < 1e-6 } && times.count == 4 && times.last == 1)
        #expect(animation.preferredFrameRateRange.maximum == 10, "ten a second show all of it on time")
    }

    @Test("The frame rate is as low as the delays allow", arguments: [
        ([0.1, 0.1], 10), ([0.5, 0.1, 1], 10), ([0.05, 0.05], 20), ([0.1, 0.05], 20), ([0.07, 0.07], 30), ([0.04, 0.04], 60), ([0.04, 0.033, 0.04], 60), ([0.02, 0.5], 60), ([1.0 / 60, 1.0 / 60], 60),
    ] as [([Double], Float)])
    func rate(durations: [Double], expected: Float) throws {
        let icon = IconFrames(images: durations.map { _ in plain(red) }, durations: durations, scale: 1)
        let range = try #require(icon.animation()).preferredFrameRateRange
        #expect(range.preferred == expected && range.maximum == expected && range.minimum <= expected)
        // Whatever the rate, no frame may be shorter than one tick.
        #expect(durations.allSatisfy { $0 * Double(expected) > 0.99 })
    }

    @Test("90 frames of 500 by 500 load quickly and end up small") func cost() throws {
        let file = try gif((0..<90).map { index in
            draw(500, 500, background: rgb(0x3060A0)) { for k in 0..<12 { $0.disc(rgb(0xFF8000 + k * 20), 250 + 150 * cos(Double(index + k * 7) / 14), 250 + 150 * sin(Double(index + k * 7) / 14), 40) } }
        }, Array(repeating: 0.04, count: 90))
        var icon: IconFrames?
        let time = try ContinuousClock().measure { icon = try load(file, scale: 2) }
        let result = try #require(icon)
        expectSound(result)
        let bytes = result.images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        print("90 frames of 500 by 500, \(file.count / 1024) KB on disk: \(time), \(bytes / 1024) KB decoded")
        #expect(result.images.count == 90 && bytes < 8 * 1024 * 1024 && time < .seconds(5))
    }
}

@Suite("Accent colour") struct AccentTests {
    private func contrast(_ colour: CGColor, _ other: Double) -> Double {
        func linear(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let c = colour.components ?? []
        let own = 0.2126 * linear(c[0]) + 0.7152 * linear(c[1]) + 0.0722 * linear(c[2])
        return (max(own, other) + 0.05) / (min(own, other) + 0.05)
    }

    @Test("Readable on light and on dark, with the hue of the picture", arguments: [(0xE02020, 0), (0xFFD23F, 0), (0x20B040, 1), (0x2040E0, 2), (0x8030E0, 2)])
    func readable(colour: Int, strongest: Int) throws {
        let icon = try load(png(draw(60, 60, background: rgb(0xF4F4F4)) { $0.disc(rgb(colour), 30, 30, 18) }))
        let accent = try #require(IconLoader.accent(of: icon))
        #expect(contrast(accent.light, 1) >= 4.45)
        #expect(contrast(accent.dark, 0.013) >= 4.45)
        for version in [accent.light, accent.dark] {
            let parts = try #require(version.components)
            #expect(parts[..<3].max() == parts[strongest], "\(parts)")
            #expect(parts[..<3].max()! - parts[..<3].min()! > 0.2, "it should be lively: \(parts)")
        }
    }

    @Test("Grey pictures have none") func grey() throws {
        #expect(IconLoader.accent(of: try load(png(draw(60, 60, background: rgb(0x808080)) { $0.disc(rgb(0x202020), 30, 30, 20) }))) == nil)
        #expect(IconLoader.accent(of: try load(png(draw(60, 60) { $0.disc(rgb(0xFFFFFF), 30, 30, 20) }))) == nil)
    }

    @Test("A blank first frame doesn't matter") func laterFrames() throws {
        let icon = try load(gif([plain(0xFFFFFF), plain(0xFFFFFE), plain(blue), plain(blue - 1)], [0.1, 0.1, 0.1, 0.1]))
        let accent = try #require(IconLoader.accent(of: icon)?.light.components)
        #expect(accent[2] > accent[0] && accent[2] > accent[1])
    }
}

extension TimingTests {
    @Test func sevenDrawingsStaySeven() throws {
        try inFolder { folder in
            for share in [0.6, 0.45, 0.35, 0.28] {
                // A figure that takes up this much of the height, with something high above it in one of the drawings.
                let frames = (0..<7).map { i in
                    draw(512, 512) { pen in
                        pen.box(rgb(0x3355AA), 206 + Double(i) * 3, 500 - 480 * share, 100, 480 * share)
                        if i == 3 { pen.box(rgb(0xE84040), 10, 12, 480, 10) }
                    }
                }
                let move = folder.appending(path: "rocket.png")
                try SpriteSheet.write(SpriteSheet.sequence(frames, for: .christmas), to: move)
                for size in [76.0, 120, 160] {
                    let act = try Act.load(move, pose: .christmas, size: size, scale: 2, takingOverFrom: Stance(height: size * 0.95, bottom: 2, middle: size / 2))
                    #expect(act.frames.images.reduce(0) { $0 + $1.bytesPerRow * $1.height } <= IconLoader.maxDecodedBytes)
                    #expect(act.body != nil)
                    #expect(act.frames.images.count == 7, "size \(size), share \(share)")
                }
            }
        }
    }
}

extension TimingTests {
    /// What a drawing rig makes now. Fewer pixels, if it has to be, but never fewer drawings.
    @Test func twentyEightDrawingsStayTwentyEight() throws {
        try inFolder { folder in
            for share in [0.6, 0.28] {
                let frames = (0..<28).map { i in
                    (draw(512, 512) { pen in
                        pen.box(rgb(0x3355AA), 180 + Double(i) * 3, 500 - 480 * share, 100, 480 * share)
                        if i == 13 { pen.box(rgb(0xE84040), 10, 12, 480, 10) }
                    }, i % 4 == 3 ? 0.033 : 0.04)
                }
                let move = folder.appending(path: "wave.png")
                try SpriteSheet.write(frames, to: move)
                for size in [76.0, 120, 160] {
                    let act = try Act.load(move, pose: .done, size: size, scale: 2, takingOverFrom: Stance(height: size * 0.95, bottom: 2, middle: size / 2))
                    #expect(act.frames.images.reduce(0) { $0 + $1.bytesPerRow * $1.height } <= IconLoader.maxDecodedBytes)
                    #expect(act.frames.images.count == 28, "size \(size), share \(share)")
                }
            }
        }
    }
}

extension AccentTests {
    @Test func aColourFromTheIconReadsOnEveryTheme() throws {
        for step in 0..<36 {
            let color = NSColor(hue: Double(step) / 36, saturation: 0.85, brightness: 0.9, alpha: 1)
            let frames = IconFrames(images: [draw(40, 40) { $0.disc(color.cgColor, 20, 20, 18) }], durations: [0], scale: 1)
            let pair = try #require(IconLoader.accent(of: frames))
            let accent = try Accent(light: #require(NSColor(cgColor: pair.light)), dark: #require(NSColor(cgColor: pair.dark)))
            for palette in Palette.all {
                let tones = Tones(palette), checked = accent.checked(on: tones)
                for (color, side) in [(checked.light, tones.light), (checked.dark, tones.dark)] {
                    let text = Theme.rgb(color)
                    for ground in [side.ground, side.raised] {
                        #expect(Contrast.ratio(text, Contrast.mix(ground, text, Contrast.labelTint)) >= 4.5)
                    }
                    #expect(Contrast.ratio(text, side.hover) >= 4.5)
                    #expect(Contrast.ratio(text, Theme.rgb(Theme.ink(on: color))) >= 4.5)
                }
            }
        }
    }
}
