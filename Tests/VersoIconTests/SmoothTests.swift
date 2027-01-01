import CoreGraphics
import Foundation
import Testing
@testable import VersoCore
@testable import VersoUI

@Suite("Pictures between drawings")
struct SmoothTests {
    @Test(.enabled(if: Between.supported, "This Mac has no low latency frame interpolation"))
    func colours() async throws {
        for size in [96, 151, 320] {
            let height = size + 17
            let painter = try Between(width: size, height: height)
            let a = draw(size, height) { pen in
                for (i, colour) in [0xDC4422, 0x1684DE, 0x15D35C, 0x000000, 0xFFFFFF].enumerated() {
                    pen.box(rgb(colour), 7, Double(i * 18 + 8), Double(size - 14), 18)
                }
            }
            let original = try #require(SpriteSheet.Pixels(a))
            for image in try await painter.pictures(a, a, [1, 4, 7]) {
                let pixels = try #require(SpriteSheet.Pixels(image))
                var worst = 0, middle = 0
                for i in stride(from: 0, to: original.bytes.count, by: 4) where original.bytes[i+3] == 255 {
                    for c in i...i+3 {
                        let error = abs(Int(original.bytes[c]) - Int(pixels.bytes[c]))
                        worst = max(worst, error)
                        if i/4%size == 40 && (i/4/size - 8) % 18 == 8 { middle = max(middle, error) }
                    }
                }
                #expect(middle <= 3)
                #expect(worst <= 3)
            }
        }
    }

    @Test(.enabled(if: Between.supported, "This Mac has no low latency frame interpolation"))
    func movingSquare() async throws {
        for size in [96, 173, 256] {
            let painter = try Between(width: size, height: size)
            func square(_ x: Double) -> CGImage { draw(size, size) { $0.box(rgb(0xDC4422), x, 20, 54, 54) } }
            let images = try await painter.pictures(square(10), square(22), [4, 8, 12])
            for (n, image) in images.enumerated() {
                let p = try #require(SpriteSheet.Pixels(image))
                var mass = 0.0, moment = 0.0, error = 0
                for i in stride(from: 0, to: p.bytes.count, by: 4) {
                    let x = i / 4 % size, y = i / 4 / size, a = Double(p.bytes[i+3])
                    mass += a
                    moment += (Double(x) + 0.5) * a
                    if (27...59).contains(x), (25...68).contains(y) {
                        error = max(error, 255 - Int(a))
                    }
                }
                let center = moment / mass, expected = 40.0 + Double(n * 3)
                #expect(abs(center - expected) < 2.5)
                #expect(error == 0)
                // Nothing is left over far away from it, not even a trace, and every colour fits its alpha.
                #expect((0..<size).allSatisfy { y in (0..<size).allSatisfy { x in (x < 84 && y < 82) || p.bytes[(y * size + x) * 4 + 3] == 0 } })
                #expect(stride(from: 0, to: p.bytes.count, by: 4).allSatisfy { i in p.bytes[i...i+2].allSatisfy { $0 <= p.bytes[i+3] } })
                let i = (44 * size + 40) * 4
                let drift = zip(p.bytes[i...i+2], [220, 68, 34]).map { abs(Int($0) - $1) }.max()!
                #expect(drift <= 3)
            }
        }
    }

    /// Every sixteenth is a place of its own, further on than the one before.
    @Test(.enabled(if: Between.supported, "This Mac has no low latency frame interpolation"))
    func everyStepGoesOn() async throws {
        let painter = try Between(width: 160, height: 100)
        func square(_ x: Double) -> CGImage { draw(160, 100) { $0.box(rgb(0xDC4422), x, 20, 54, 54) } }
        let images = try await painter.pictures(square(16), square(48), Array(1...15))
        let centres = try images.map { image in
            let p = try #require(SpriteSheet.Pixels(image))
            var mass = 0.0, moment = 0.0
            for i in stride(from: 0, to: p.bytes.count, by: 4) { let a = Double(p.bytes[i+3]); mass += a; moment += (Double(i / 4 % 160) + 0.5) * a }
            return moment / mass
        }
        #expect(centres.count == 15 && zip(centres, centres.dropFirst()).allSatisfy { $0 + 0.5 < $1 }, "\(centres.map { ($0 * 10).rounded() / 10 })")
        #expect(centres[0] > 43.2 && centres[14] < 74.8, "and none of them is a drawing already")
    }

    @Test func beatsAndCuts() {
        for beats in [[0.3], Pose.strike.beats, Array(repeating: 0.65, count: 16), [0.06, 0.12, 0.26, 0.4], Array(repeating: 0.04, count: 28), (0..<32).map { $0 % 3 == 0 ? 0.033 : 0.04 }] {
            for rounds: Int? in [1, 2, nil] {
                let line = Timeline.move(beats, rounds: rounds), count = rounds ?? 5
                let all = line.first + Array(repeating: line.again, count: count - 1).flatMap { $0 } + line.end
                #expect(all.first?.picture == .init(0) && all.last?.picture == .init(0))
                #expect(all.allSatisfy { $0.seconds > 0 })
                let holds = all.filter { $0.picture.eighth == 0 && $0.picture.from != 0 }.map(\.picture.from)
                if beats.count > 1 {
                    var order: [Int] = []
                    for i in holds where order.last != i { order.append(i) }
                    #expect(order == Array(repeating: Array(1...beats.count), count: count).flatMap { $0 })
                }
                var clock = 0.0, cut = line.lead, index = 0
                for step in all {
                    let p = step.picture
                    if p.eighth != 0 {
                        let a = p.from == 0 ? 0.3 : beats[p.from-1], b = p.to == 0 ? 0.3 : beats[p.to-1]
                        let span = min(0.28, 0.6 * min(a, b)), phases = Timeline.eighths[min(7, max(1, Int((span * 30).rounded())))]
                        #expect(abs(step.seconds * Double(phases.count) - span) < 0.000001)
                        if phases.first == p.eighth && beats.count > 1 {
                            #expect(abs(clock + span / 2 - cut) < 0.000001)
                            cut += beats[index % beats.count]
                            index += 1
                        }
                    }
                    clock += step.seconds
                }
                let total = line.lead + beats.reduce(0, +) * Double(count) + 0.3 * min(0.3, beats.last!) + 1.0 / 60
                #expect(abs(clock - total) < 0.000001)
                #expect(abs(clock - line.length(rounds: count)) < 0.000001)
                if let rounds {
                    #expect(abs(line.length(rounds: rounds) * line.pace(rounds: rounds) - min(clock, 3.4)) < 0.000001)
                } else { #expect(line.pace(rounds: nil) == 1) }
                let again: Double = line.again.map(\.seconds).reduce(0, +), whole: Double = beats.reduce(0, +)
                if rounds != 1 { #expect(abs(again - whole) < 0.000001) }
            }
        }
    }

    /// What a drawing rig makes now: twice as many drawings, each half as long.
    @Test func twentyEightQuickDrawingsGetPicturesInBetweenButNoMoreThanSixtyASecond() {
        func between(_ line: Timeline, _ from: Int) -> Int { line.first.filter { $0.picture.from == from && $0.picture.to == from + 1 && $0.picture.sixteenth != 0 }.count }
        func perSecond(_ steps: [Timeline.Step]) -> Double { Double(steps.count) / steps.map(\.seconds).reduce(0, +) }
        let swing = Timeline.Swing(out: 0.3, back: 0.3, isFine: true)
        for beats in [Array(repeating: 0.04, count: 28), (0..<28).map { $0 % 4 == 3 ? 0.033 : 0.04 }] {
            for rounds: Int? in [1, nil] {
                for swing in [swing, nil] {
                    let line = Timeline.move(beats, rounds: rounds, swing: swing)
                    #expect((1..<28).allSatisfy { between(line, $0) == 1 }, "one picture half way between every two drawings")
                    #expect(perSecond(line.first) <= 60 && perSecond(line.first + line.again + line.end) <= 60)
                    #expect(line.again.isEmpty || perSecond(line.again) <= 60)
                    #expect((line.first + line.again + line.end).allSatisfy { $0.seconds > 0 })
                }
            }
        }
        // Drawings as long as before are as smooth as before, and the quick ones need no more room than they do.
        let before = Timeline.move(Array(repeating: 0.08, count: 14), rounds: 1, swing: swing), now = Timeline.move(Array(repeating: 0.04, count: 28), rounds: 1, swing: swing)
        #expect((1..<14).allSatisfy { between(before, $0) == 4 })
        #expect(now.pictures.count <= before.pictures.count, "\(now.pictures.count) pictures, before \(before.pictures.count)")
        // With no room for two pictures in a beat, it goes straight on.
        let quickest = Timeline.move(Array(repeating: 0.03, count: 32), rounds: 1, swing: swing)
        #expect((1..<32).allSatisfy { between(quickest, $0) == 0 } && perSecond(quickest.first) <= 60)
        #expect(quickest.first.allSatisfy { $0.seconds > 0 } && abs(quickest.length(rounds: 1) - 0.96 - 0.6 - 2.0 / 60) < 1e-9)
    }

    @Test func oneGesture() {
        let line = Timeline.gesture, gesture = line.first
        #expect(line.again.isEmpty && line.end.isEmpty && line.beats.isEmpty)
        #expect(line.length(rounds: 1) <= Pose.longest)
        #expect(gesture.first?.picture.from == 0 && gesture.last?.picture.to == 0)
        #expect(gesture.allSatisfy { abs($0.seconds * 20 - ($0.seconds * 20).rounded()) < 0.0001 })
        #expect(gesture.filter { $0.picture.eighth == 0 }.map(\.picture.from) == [4, 5, 6, 5, 6, 5, 6, 7])
        #expect(gesture.filter { $0.picture.from == 5 && $0.picture.to == 6 }.map(\.picture.eighth) == [2,4,6,6,4,2,2,4,6,6,4,2,2,4,6])
    }

    private func job(_ folder: URL) -> SmoothJob {
        SmoothJob(root: folder, idle: "one.rest.png", outfit: nil, move: "two.png", pose: "done", size: 76, cartoon: false, background: "keep")
    }

    @Test func names() {
        let first = job(URL(filePath: "/tmp"))
        // Existing films survive an update. A new name means all moves are drawn once more, the last time because there can be twice as many drawings now.
        #expect(first.name == "c264831bfb582eaea8a5dbea8d92598677a9bc3ab8118d4e860c83e107bd848c")
        var cartoon = first
        cartoon.cartoon = true
        #expect(cartoon.name != "cc3f211cb52675aaf50e8c5c88e2c55de6c1b9e5b8fff6228178b2785516cb73")
        var names = Set([first.name])
        var a = first; a.idle = "new.png"; names.insert(a.name)
        a = first; a.outfit = "hat.png"; names.insert(a.name)
        a = first; a.move = "wave.png"; names.insert(a.name)
        a = first; a.pose = "held"; names.insert(a.name)
        a = first; a.size += 1; names.insert(a.name)
        a = first; a.cartoon = true; names.insert(a.name)
        a = first; a.background = "circle"; names.insert(a.name)
        #expect(names.count == 8)
    }

    @Test func onlySoMuchRoomForOthers() throws {
        try inFolder { folder in
            let job = job(folder), files = FileManager.default
            try job.home.prepare()
            func put(_ letter: String, days: Double, ending: String = "plist") throws -> URL {
                let file = job.home.ready.appending(path: String(repeating: letter, count: 64) + "." + ending)
                try SmoothJob.write(Data(count: 1000), to: file)
                try files.setAttributes([.modificationDate: Date.now - days * 86400], ofItemAtPath: file.path)
                return file
            }
            func names(_ letters: String) -> Set<String> { Set(letters.map { String(repeating: $0, count: 64) }) }
            let here = try put("a", days: 40), b = try put("b", days: 1), c = try put("c", days: 9), d = try put("d", days: 20), old = try put("e", days: 4), young = try put("f", days: 2), failed = try put("c", days: 9, ending: "failed")
            let foreign = job.home.ready.appending(path: "notes.txt")
            try Data("mine".utf8).write(to: foreign)
            job.tidy(keeping: names("a"), others: names("bcd"), room: 2500)
            func there(_ file: URL) -> Bool { files.fileExists(atPath: file.path) }
            #expect(there(here) && there(b) && there(c) && !there(d), "the one worn longest ago goes first")
            #expect(!there(old) && there(young) && there(failed) && there(foreign))
            // Being worn counts, not when it was drawn.
            let date = try #require(try here.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            #expect(date > Date.now - 60)
            job.tidy(keeping: names("b"), others: names("ac"), room: 1000)
            #expect(there(here) && there(b) && !there(c))
        }
    }

    @Test func shortOrFast() throws {
        try inFolder { folder in
            let job = job(folder)
            try job.home.prepare()
            let image = draw(88, 96, background: rgb(0x348654))
            let file = job.home.icon.appending(path: "two.png")
            for (count, time, allowed) in [(33, 0.1, false), (32, 0.03, true), (28, 0.04, true), (16, 0.06, true), (3, 0.02, false)] {
                try SpriteSheet.write(Array(repeating: (image, time), count: count), to: file)
                #expect((IconLoader.drawingSize(file) != nil) == allowed)
            }
            try SpriteSheet.write([(image, 1)], to: file)
            #expect(job.prepare())
            #expect(!job.prepare())
            #expect(job.prepare(now: .now.addingTimeInterval(4 * 86400)))
            try Data("older build".utf8).write(to: job.note)
            #expect(job.prepare())
            // After a crash nothing is tried any more, whatever it is about, until there is another macOS or Verso.
            var other = job
            other.size += 1
            try SmoothJob.write(SmoothJob.build, to: job.crash)
            #expect(!other.prepare() && !other.prepare(now: .now.addingTimeInterval(40 * 86400)))
            try Data("older build".utf8).write(to: job.crash)
            #expect(other.prepare())
        }
    }

    @Test(.enabled(if: Between.supported, "This Mac has no low latency frame interpolation"))
    func archive() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let job = job(root)
        try job.home.prepare()
        defer { try? FileManager.default.removeItem(at: root) }
        let idle = job.home.icon.appending(path: job.idle)
        let figure = draw(147, 176) { $0.box(rgb(0x884488), 12, 15, 120, 140) }
        try SpriteSheet.write([(figure, 1)], to: idle)
        let wide = draw(231, 174) { pen in pen.box(rgb(0x558833), 56, 12, 120, 140); pen.box(rgb(0x558833), 124, 20, 104, 10) }
        try SpriteSheet.write([(wide, 1), (figure, 1)], to: job.home.icon.appending(path: "two.png"))
        try await job.make()
        let saved = try Data(contentsOf: job.file)
        let act = try #require(job.read()), film = try #require(act.smooth)
        let original = try Resting.load(idle, size: job.size, scale: 2, cartoon: false)
        let stance = IconView.stance(of: original, at: job.size)
        let move = try Act.load(job.home.icon.appending(path: "two.png"), pose: .done, size: job.size, scale: 2, takingOverFrom: stance)
        #expect(act.frame.minX + act.stance.middle == move.frame.minX + move.stance.middle)
        #expect(act.frame.minY + act.stance.bottom == move.frame.minY + move.stance.bottom)
        let box = CGRect(x: 2 * (move.frame.minX - act.frame.minX), y: 2 * (act.frame.maxY - move.frame.maxY), width: move.frame.width * 2, height: move.frame.height * 2)
        for (image, saved) in zip(move.frames.images, act.frames.images) {
            let cut = try #require(saved.cropping(to: box))
            let same = SpriteSheet.Pixels(image)?.bytes == SpriteSheet.Pixels(cut)?.bytes
            #expect(same)
        }
        let rest = original.images[0], from = try #require(SpriteSheet.Pixels(rest))
        let x = ((job.size * 2 - Double(rest.width)) / 2).rounded() - act.frame.minX * 2
        let y = act.frame.maxY * 2 - ((job.size * 2 - Double(rest.height)) / 2).rounded() - Double(rest.height)
        for image in [film.frames(film.timeline.first).images.first!, film.frames(film.timeline.end).images.last!] {
            let cut = try #require(image.cropping(to: CGRect(x: x, y: y, width: Double(rest.width), height: Double(rest.height))))
            let pixels = try #require(SpriteSheet.Pixels(cut))
            let same = pixels.bytes == from.bytes
            #expect(same)
        }
        // A rig's twenty-eight quick drawings become a film too, with a picture between every two of them.
        let frames = (0..<28).map { i in (draw(231, 174) { $0.box(rgb(0x558833), 20 + Double(i) * 3, 12, 120, 140) }, 0.04) }
        try SpriteSheet.write(frames, to: job.home.icon.appending(path: "two.png"))
        try await job.make()
        let quick = try #require(job.read()), line = try #require(quick.smooth?.timeline)
        #expect(quick.frames.images.count == 28 && line.beats.count == 28)
        #expect((1..<28).allSatisfy { i in line.pictures.contains { $0.from == i && $0.to == i + 1 && $0.sixteenth != 0 } })
        #expect(Double(line.first.count) / line.length(rounds: 1) <= 60)
        var wrong = try PropertyListDecoder().decode(SmoothJob.Archive.self, from: saved)
        wrong.version += 1
        for data in [Data(), saved.prefix(saved.count / 2), try PropertyListEncoder().encode(wrong)] {
            try SmoothJob.write(data, to: job.file)
            #expect(job.read() == nil)
            #expect(!job.exists)
        }
    }
}
