import CoreGraphics
import Foundation
import Testing
@testable import VersoUI

private let ink = rgb(0x201030), orange = rgb(0xF5A030)

/// A round face with a dark outline and a white mouth, which must not be mistaken for background.
private func face(_ context: CGContext, _ x: Double = 100, _ y: Double = 100) {
    context.disc(ink, x, y, 62)
    context.disc(orange, x, y, 55)
    context.disc(rgb(0xFFFFFF), x, y + 20, 18)
    for side in [-1.0, 1] { context.disc(ink, x + side * 22, y - 15, 7) }
}

/// Puts the result on black, where every leftover of a white background shows, and returns the brightest pixel around the outside.
private func brightestFringe(_ image: CGImage) -> Int {
    let pixels = Pixels(image)
    var brightest = 0
    for y in 0..<pixels.height {
        // From both sides inwards, over everything that isn't solid yet, and one pixel further.
        for row in [Array(0..<pixels.width), (0..<pixels.width).reversed()] {
            for x in row {
                brightest = max(brightest, pixels[x, y].brightness)
                if pixels[x, y].a > 250 { break }
            }
        }
    }
    return brightest
}

@Suite("Background") struct BackgroundTests {
    @Test("A flat background is cleared, whatever its colour", arguments: [0xFFFFFF, 0x58BF8C, 0x101014, 0xF0E0D0]) func flat(colour: Int) throws {
        let picture = draw(300, 260, background: rgb(colour)) { face($0, 170, 130) }
        for file in try [png(picture), encode([picture], as: "public.jpeg", quality: 0.5)] {
            let icon = try load(file, scale: 2, background: .remove), pixels = Pixels(icon.images[0])
            expectSound(icon)
            // A trace of noise around the subject may stay, but no more.
            #expect(min(icon.pointSize.width, icon.pointSize.height) >= 71, "trimmed to the face: \(icon.pointSize)")
            for (x, y) in [(0.0, 0.0), (1, 0), (0, 1), (1, 1)] { #expect(pixels.at(x, y).a == 0) }
            #expect(pixels.at(0.5, 0.25).isNear(0xF5A030) && pixels.at(0.5, 0.66).isNear(0xFFFFFF), "white inside the subject stays")
        }
    }

    @Test("No pale line is left, and the edge is soft") func softEdge() throws {
        // The same face, once drawn small and enlarged, so that its edges are blurry.
        let small = draw(75, 75, background: rgb(0xFFFFFF)) { $0.scaleBy(x: 0.375, y: 0.375); face($0) }
        let blurry = draw(600, 600) { $0.interpolationQuality = .medium; $0.draw(small, in: CGRect(x: 0, y: 0, width: 600, height: 600)) }
        let sharp = draw(600, 600, background: rgb(0xFFFFFF)) { $0.scaleBy(x: 3, y: 3); face($0) }
        for picture in [sharp, blurry] {
            for file in try [png(picture), encode([picture], as: "public.jpeg", quality: 0.6)] {
                let image = try load(file, scale: 2, background: .remove).images[0]
                #expect(brightestFringe(image) < 70, "the outline is dark, so anything bright comes from the background")
                #expect(Pixels(image).all.count { (20...235).contains($0.a) } > 100, "steps instead of a soft edge")
            }
        }
    }

    @Test("Every frame of an animation is cleared the same way") func everyFrame() throws {
        // In the third frame the subject covers most of the edge.
        let frames = [60.0, 100, 140].map { x in draw(200, 200, background: rgb(0xFFFFFF)) { face($0, x) } } + [draw(200, 200, background: rgb(0xFFFFFF)) { $0.box(orange, 0, 0, 200, 150) }]
        let icon = try load(gif(frames, [0.1, 0.1, 0.1, 0.1]), background: .remove)
        #expect(icon.images.count == 4)
        for image in icon.images { #expect(Pixels(image).at(0.02, 0.98).a == 0 && Pixels(image).visible != nil) }
    }

    @Test("Changing background colours are cleared too") func changingColours() throws {
        let frames = [0xFF4060, 0x40D080, 0x4070FF, 0xFFE040].map { colour in draw(200, 200, background: rgb(colour)) { face($0) } }
        for image in try load(gif(frames, [0.1, 0.1, 0.1, 0.1]), background: .remove).images {
            #expect(Pixels(image).at(0, 0).a == 0 && Pixels(image).at(0.5, 0.25).isNear(0xF5A030, within: 40))
        }
    }

    @Test("Without a flat background, animations stay as they are") func busyAnimation() throws {
        let frames = (0..<3).map { step in
            draw(120, 120) { for x in 0..<12 { for y in 0..<12 { $0.box(rgb((x * 21) << 16 | (y * 21) << 8 | step * 80), Double(x) * 10, Double(y) * 10, 10, 10) } } }
        }
        let file = try gif(frames, [0.1, 0.1, 0.1])
        let (kept, removed) = (try load(file), try load(file, background: .remove))
        #expect(kept.images.map { Pixels($0).bytes } == removed.images.map { Pixels($0).bytes })
    }

    @Test("Nothing is removed when nothing would be left") func oneColour() throws {
        for file in try [png(draw(80, 80, background: rgb(0x3070E0))), gif([draw(80, 80, background: rgb(0x3070E0)), draw(80, 80, background: rgb(0xE07030))], [0.1, 0.1])] {
            let icon = try load(file, background: .remove)
            #expect(Pixels(icon.images[0]).all.allSatisfy { $0.isNear(0x3070E0, within: 3) })
        }
    }

    @Test("Cut-outs have no background to remove") func alreadyCutOut() throws {
        let file = try png(draw(300, 300) { face($0, 150, 150); $0.box(rgb(0x2060E0), 20, 280, 40, 20) })
        #expect(Pixels(try load(file).images[0]).bytes == Pixels(try load(file, background: .remove).images[0]).bytes)
    }

    @Test("Photos: the subject is lifted, or the picture stays. Never an error, never empty") func photos() throws {
        // A shaded figure in front of a noisy gradient. Vision may or may not see a subject in something this artificial.
        let photo = draw(700, 500) { context in
            let sky = CGGradient(colorsSpace: nil, colors: [rgb(0x7090C0), rgb(0xD0B080), rgb(0x406030)] as CFArray, locations: nil)!
            context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 200, y: 500), options: [.drawsAfterEndLocation])
            context.noise(700, 500, strength: 0.25, step: 4)
            let skin = CGGradient(colorsSpace: nil, colors: [rgb(0xFFD0A0), rgb(0xA05030)] as CFArray, locations: nil)!
            for (x, y, radius) in [(350.0, 360.0, 130.0), (350, 190, 80)] {
                context.saveGState()
                context.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
                context.clip()
                context.drawRadialGradient(skin, startCenter: CGPoint(x: x - radius / 3, y: y - radius / 3), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: radius * 1.2, options: [])
                context.restoreGState()
            }
        }
        let noise = draw(400, 400, background: rgb(0x808080)) { $0.noise(400, 400, strength: 1, step: 4) }
        for picture in [photo, noise] {
            let icon = try load(encode([picture], as: "public.jpeg", quality: 0.9), scale: 2, background: .remove)
            expectSound(icon)
            #expect(max(icon.pointSize.width, icon.pointSize.height) == 72)
            #expect(Pixels(icon.images[0]).all.count { $0.a > 200 } * 20 > icon.images[0].width * icon.images[0].height, "hardly anything left")
        }
    }

    @Test("Circles are centred, as large as the icon, and soft") func circle() throws {
        // Wide, with a different colour left and right of the square in the middle.
        let icon = try load(png(draw(600, 300, background: rgb(0x30A060)) { $0.box(rgb(0xE02020), 0, 0, 140, 300); $0.box(rgb(0xE02020), 460, 0, 140, 300) }), size: 60, scale: 2, background: .circle)
        let pixels = Pixels(icon.images[0])
        #expect(icon.pointSize == CGSize(width: 60, height: 60))
        for y in stride(from: 0, to: 120, by: 7) {
            for x in stride(from: 0, to: 120, by: 7) {
                let distance = hypot(Double(x) + 0.5 - 60, Double(y) + 0.5 - 60)
                if distance < 58 { #expect(pixels[x, y].isNear(0x30A060, within: 3)) }
                if distance > 61 { #expect(pixels[x, y].a == 0) }
            }
        }
        #expect(pixels.all.count { (20...235).contains($0.a) } > 60)
    }
}

@Suite("Cartoon") struct CartoonTests {
    private func roughness(_ image: CGImage, _ x: Range<Int>, _ y: Range<Int>) -> Double {
        let pixels = Pixels(image), values = y.flatMap { y in x.map { Double(pixels[$0, y].brightness) } }, mean = values.reduce(0, +) / Double(values.count)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
    }

    @Test("Off unless asked for") func optional() throws {
        try inFolder { folder in
            let url = folder.appending(path: "a.png")
            try png(draw(100, 100, background: rgb(0xFFFFFF)) { face($0, 50, 50) }).write(to: url)
            let plain = try IconLoader.load(url, size: 72, scale: 2, background: .keep), off = try IconLoader.load(url, size: 72, scale: 2, background: .keep, cartoon: false)
            let on = try IconLoader.load(url, size: 72, scale: 2, background: .keep, cartoon: true)
            #expect(Pixels(plain.images[0]).bytes == Pixels(off.images[0]).bytes && Pixels(plain.images[0]).bytes != Pixels(on.images[0]).bytes)
            #expect(on.pointSize == plain.pointSize)
        }
    }

    @Test("Texture is flattened and contours are drawn") func drawn() throws {
        // Two rough halves that are equally bright, so that only the colour tells them apart.
        let picture = draw(400, 400, background: rgb(0xD08060)) { $0.box(rgb(0x60A0D0), 200, 0, 200, 400); $0.noise(400, 400, strength: 0.2, step: 3) }
        let (before, after) = (try load(png(picture), scale: 2).images[0], try load(png(picture), scale: 2, cartoon: true).images[0])
        #expect(roughness(after, 15..<55, 15..<130) < roughness(before, 15..<55, 15..<130) * 0.6)
        let row = (62..<82).map { x in (40..<100).reduce(0) { $0 + Pixels(after)[x, $1].brightness } / 60 }
        let sides = min(Pixels(after)[45, 72].brightness, Pixels(after)[100, 72].brightness)
        #expect(row.min()! < sides - 25, "a dark line should run along the border: \(row)")
        #expect(Pixels(after).all.allSatisfy { $0.a == 255 }, "and no outline or frame around a whole picture")
    }

    @Test("Cut-outs get a dark contour and a light rim, inside the size") func sticker() throws {
        let icon = try load(png(draw(400, 400, background: rgb(0x40A070)) { $0.disc(rgb(0xE06080), 200, 200, 120) }), scale: 2, background: .remove, cartoon: true)
        let pixels = Pixels(icon.images[0])
        #expect(icon.pointSize == CGSize(width: 72, height: 72))
        let row = (0..<20).map { pixels[$0, 72] }
        let rim = try #require(row.firstIndex { $0.a > 200 })
        #expect(rim <= 2 && row[rim + 1].brightness > 215, "light outside")
        #expect(row[(rim + 1)...].contains { $0.brightness < 120 }, "a dark line inside of it")
        #expect(pixels.at(0.5, 0.5).r > 200 && pixels.at(0.5, 0.5).a == 255)
        #expect(pixels.at(0.02, 0.02).a == 0)
    }

    @Test("Equal frames look equal, so nothing flickers") func steady() throws {
        let frames = [0.0, 30, 0].map { x in draw(160, 160, background: rgb(0xFFFFFF)) { face($0, 80 + x, 80) } }
        let icon = try load(gif(frames, [0.1, 0.1, 0.1]), scale: 2, background: .remove, cartoon: true)
        try #require(icon.images.count == 3)
        #expect(Pixels(icon.images[0]).bytes == Pixels(icon.images[2]).bytes && Pixels(icon.images[0]).bytes != Pixels(icon.images[1]).bytes)
    }

    @Test("Works together with every background, size and shape", arguments: IconBackground.allCases) func combinations(background: IconBackground) throws {
        for (width, height, size) in [(300, 40, 48.0), (40, 300, 160), (9, 9, 72), (200, 200, 600)] {
            let picture = draw(width, height, background: rgb(0xFFFFFF)) { $0.disc(rgb(0x3060D0), Double(width) / 2, Double(height) / 2, Double(min(width, height)) * 0.4) }
            let icon = try load(png(picture), size: size, scale: 2, background: background, cartoon: true)
            expectSound(icon)
            #expect(Double(max(icon.pointSize.width, icon.pointSize.height)) == size)
        }
    }

    @Test("90 frames are done in time") func cost() throws {
        let file = try gif((0..<90).map { index in draw(500, 500, background: rgb(0xFFFFFF)) { face($0, 180 + 80 * cos(Double(index) / 14), 180 + 80 * sin(Double(index) / 14)) } }, Array(repeating: 0.04, count: 90))
        var icon: IconFrames?
        let time = try ContinuousClock().measure { icon = try load(file, scale: 2, cartoon: true) }
        expectSound(try #require(icon))
        print("90 frames of 500 by 500 as a cartoon: \(time)")
        // Less than one second when optimised. Test builds aren't, share the machine with the other tests, and that may be an old one.
        #expect(try #require(icon).images.count == 90 && time < .seconds(30))
    }
}

extension CartoonTests {
    @Test func theFinishStaysInAMove() throws {
        try inFolder { folder in
            func figure(_ arm: Double) -> CGImage {
                draw(300, 400) { pen in
                    pen.box(rgb(0x3355AA), 90, 180, 120, 200); pen.disc(rgb(0xE8A070), 150, 110, 80)
                    for x in [120.0, 180] { pen.disc(rgb(0x201020), x, 100, 9) }
                    pen.box(rgb(0xD04040), 200, 200 + arm, 60, 24)
                    pen.setBlendMode(.sourceAtop); pen.noise(300, 400, strength: 0.35, step: 3)
                }
            }
            let idle = folder.appending(path: "idle.rest.png"), move = folder.appending(path: "done.png")
            try SpriteSheet.write([(figure(0), 1)], to: idle)
            try SpriteSheet.write((0..<7).map { (figure(Double($0) * 8), 0.14) }, to: move)
            func rough(_ image: CGImage) -> Double {
                // Texture on the body: a cartoon has next to none.
                let p = Pixels(image); var sum = 0.0, n = 0.0
                for y in p.height * 55 / 100..<p.height * 85 / 100 { for x in p.width * 38 / 100..<p.width * 58 / 100 { sum += abs(Double(p[x, y].brightness - p[x + 1, y].brightness)); n += 1 } }
                return sum / n
            }
            for cartoon in [false, true] {
                let rest = try Resting.load(idle, size: 90, scale: 2, cartoon: cartoon, drawingsOnly: true)
                let act = try Act.load(move, pose: .done, size: 90, scale: 2, takingOverFrom: IconView.stance(of: rest, at: 90), like: idle, cartoon: cartoon)
                if cartoon {
                    #expect(rough(act.frames.images[0]) < rough(rest.images[0]) * 2)
                }
            }
        }
    }

    @Test func aCartoonStaysACartoonInAMove() throws {
        try inFolder { folder in
            let figure = draw(300, 400) { pen in
                pen.box(rgb(0x3355AA), 90, 180, 120, 200); pen.disc(rgb(0xE8A070), 150, 110, 80)
                for x in [120.0, 180] { pen.disc(rgb(0x201020), x, 100, 9) }
            }
            let idle = folder.appending(path: "idle.rest.png"), move = folder.appending(path: "done.png")
            try SpriteSheet.write([(figure, 1)], to: idle)
            try SpriteSheet.write((0..<7).map { _ in (figure, 0.14) }, to: move)
            let rest = try Resting.load(idle, size: 90, scale: 2, cartoon: true, drawingsOnly: true)
            let act = try Act.load(move, pose: .done, size: 90, scale: 2, takingOverFrom: IconView.stance(of: rest, at: 90), like: idle, cartoon: true)
            func brightRim(_ image: CGImage) -> Int {
                // The cream line around a cartoon.
                Pixels(image).all.count { $0.a > 240 && $0.r > 235 && $0.g > 230 && $0.b > 215 }
            }
            let (a, b) = (brightRim(rest.images[0]), brightRim(act.frames.images[0]))
            #expect(b > a / 3, "the finish is gone as soon as he moves: \(a) → \(b)")
        }
    }
}
