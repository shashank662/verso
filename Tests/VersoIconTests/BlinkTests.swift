import CoreGraphics
import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

@Suite("A blink without a twitch")
struct BlinkTests {
    /// Somebody with stripes and hair, so that every small shift shows. A generator moves each new drawing a little, makes it a touch
    /// larger or smaller, and its lines thicker or thinner.
    private func figure(_ eyes: Int, dx: Double = 0, dy: Double = 0, zoom: Double = 1, line: Double = 3, arm: Double = 0, tilt: Double = 0, mask: Bool = false) -> CGImage {
        draw(480, 640) { pen in
            pen.translateBy(x: 240 + dx, y: 620 + dy); pen.scaleBy(x: zoom, y: zoom); pen.translateBy(x: -240, y: -620)
            pen.box(rgb(0x5588EE), 170, 320, 140, 300)
            for y in stride(from: 345.0, to: 610, by: 26) { pen.box(rgb(0x223366), 170, y, 140, line * 2) }
            pen.disc(rgb(0xFFDD99), 240, 200, 130)
            for x in stride(from: 160.0, to: 330, by: 16) { pen.box(rgb(0x332211), x, 50, line, 60) }
            pen.box(rgb(0xCC4422), 310, 350 + arm, 80, 44)
            for (x, y) in [(180.0, 205 - tilt), (264, 205 + tilt)] { let h = mask ? 36.0 : [36, 18, 6][eyes]; pen.box(rgb(0x221122), x, y - h / 2, 36, h) }
        }
    }

    private func others(_ a: CGImage, _ b: CGImage) -> Int {
        guard let a = SpriteSheet.Pixels(a), let b = SpriteSheet.Pixels(b), a.width == b.width, a.height == b.height else { return .max }
        return stride(from: 0, to: a.bytes.count, by: 4).count { i in
            let x = i / 4 % a.width, y = i / 4 / a.width
            return !((150..<330).contains(x) && (160..<250).contains(y)) && (0..<4).contains { a.bytes[i + $0] != b.bytes[i + $0] }
        }
    }

    @Test(arguments: [(0.0, 0.0, 1.0, 3.0), (3, -2, 1, 3), (-5, 4, 1.01, 4), (2.5, 1.5, 0.99, 2.5), (7, 6, 1.012, 4)])
    func onlyTheEyelidsMove(_ dx: Double, _ dy: Double, _ zoom: Double, _ line: Double) throws {
        let came = [figure(0), figure(1, dx: dx, dy: dy, zoom: zoom, line: line), figure(2, dx: -dx, dy: dy / 2, zoom: 2 - zoom, line: line)]
        let blink = try #require(Blink(came))
        #expect(blink.isResting && blink.closes && blink.poses.count == 3)
        let eyes = blink.poses.map { Pixels($0)[198, 192] }
        #expect(eyes[0].brightness < 60 && eyes[2].isNear(0xFFDD99), "it closes where it was open")
        #expect(Pixels(blink.poses[2])[198, 205].brightness < 90 && Pixels(blink.poses[2])[282, 205].brightness < 90, "and there is a lid")
        #expect(others(blink.poses[0], blink.poses[1]) == 0 && others(blink.poses[0], blink.poses[2]) == 0, "nothing else moves")
        if dx != 0 { #expect(others(came[0], came[2]) > 2000, "(it did before)") }
    }

    /// One eye is lower than the other then, and both have to close all the way.
    @Test(arguments: [-22.0, 0, 14, 24]) func aTiltedHead(_ tilt: Double) throws {
        let blink = try #require(Blink([figure(0, tilt: tilt), figure(1, dx: 3, dy: -2, tilt: tilt), figure(2, dx: -4, dy: 1, zoom: 1.006, tilt: tilt)]))
        #expect(blink.closes)
        let shut = Pixels(blink.poses[2])
        for (x, y) in [(198, 205 - tilt), (282, 205 + tilt)] { for up in [-14, 14] { #expect(shut[x, Int(y) + up].isNear(0xFFDD99), "\(x), \(Int(y) + up)") } }
    }

    @Test func somethingElseHappens() throws {
        for shots in [[figure(0), figure(1), figure(2, arm: 90)], [figure(0), figure(0, arm: 60), figure(0)], [figure(0), figure(0), figure(0, dx: 60)]] {
            let blink = try #require(Blink(shots))
            #expect(!blink.isResting && !blink.closes && zip(blink.poses, shots).allSatisfy { $0 === $1 }, "\(blink.rest)")
        }
        #expect(Blink([figure(0), figure(1)]) == nil)
        #expect(Blink([draw(1, 1), draw(1, 1), draw(1, 1)].compactMap { $0 }) == nil, "nobody there")
    }

    /// Nobody sees them blink, but they stand still all the same.
    @Test func behindAMask() throws {
        let blink = try #require(Blink([figure(0, mask: true), figure(1, dx: 3, dy: -2, zoom: 1.01, mask: true), figure(2, dx: -2, line: 4, mask: true)]))
        #expect(blink.isResting && !blink.closes && blink.poses.allSatisfy { $0 === blink.poses[0] })
    }

    /// Somebody has saved the wrong picture under that name. It must not take the place of a celebration.
    @Test func aNameThatSaysRest() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "verso-blink-\(UUID().uuidString)", directoryHint: .isDirectory), home = folder.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func sheet(_ frames: [CGImage]) -> CGImage {
            draw(1280, 854, background: rgb(0x00FF00)) { pen in
                for (i, frame) in frames.enumerated() {
                    pen.saveGState()
                    pen.translateBy(x: CGFloat(i % 4 * 320), y: CGFloat(i / 4 * 427 + 427)); pen.scaleBy(x: 1, y: -1)
                    pen.draw(frame, in: CGRect(x: 10, y: 4, width: 300, height: 400))
                    pen.restoreGState()
                }
            }
        }
        let gesture = [30.0, 60, 90, 20].map { figure(0, arm: $0) }
        let party = sheet([figure(0), figure(0, arm: 100), figure(0, arm: 170)] + gesture), calm = sheet([figure(0), figure(1, dx: 4, dy: -3, zoom: 1.01), figure(2, dx: -3)] + gesture)
        for (name, picture, isTaken, isForRest) in [("christmas.png", party, true, false), ("christmas-rest.png", party, false, false), ("Christmas rest.png", calm, true, true), ("christmas.png", calm, true, true), ("Gemini_1.png", calm, true, true)] {
            let url = folder.appending(path: name)
            try png(picture).write(to: url)
            switch await Controller.importPicture(url, pose: .christmas, into: home, background: .keep) {
            case .success(let picture):
                let file = picture.file
                #expect(isTaken && file.hasSuffix(Resting.mark) == isForRest, "\(name)")
                let shots = try Outfit.pictures(home.appending(path: file))
                #expect(shots.count == 7)
                if isForRest {
                    let loop = try Resting.load(home.appending(path: file), size: 48, scale: 1, cartoon: false)
                    #expect(abs(loop.length - Resting.length) < 0.001 && (20...26).contains(Set(loop.images.map(ObjectIdentifier.init)).count))
                }
                try FileManager.default.removeItem(at: home.appending(path: file))
            case .failure(let problem): #expect(!isTaken && problem.message.contains("same drawing"), "\(name): \(problem.message)")
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).isEmpty, "\(name) leaves nothing behind")
        }
    }
}
