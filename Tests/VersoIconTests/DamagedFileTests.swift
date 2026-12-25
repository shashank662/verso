import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import VersoUI

/// One good file of every kind.
private func sample(_ name: String) throws -> Data {
    let still = draw(120, 90, background: rgb(0xFFFFFF)) { $0.disc(rgb(0xE06020), 60, 45, 30); $0.disc(rgb(0x2060E0), 75, 30, 12) }
    let frames = (0..<4).map { step in draw(120, 90, background: rgb(0xFFFFFF)) { $0.disc(rgb(0xE06020), 40 + Double(step) * 12, 45, 25) } }
    return switch name {
    case "GIF": try gif(frames, [0.1, 0.1, 0.1, 0.1])
    case "APNG": try encode(frames, as: "public.png", delays: [0.1, 0.1, 0.1, 0.1])
    case "HEICS": try encode(frames, as: "public.heics", delays: [0.1, 0.1, 0.1, 0.1])
    case "WebP": webp([0xE02020, 0x20B040, 0x2040E0], delays: [100, 100, 100])
    case "AVIF animation": avifAnimation
    case "AVIF": try encode([still], as: "public.avif")
    case "PNG": try encode([still], as: "public.png")
    case "JPEG": try encode([still], as: "public.jpeg", quality: 0.8)
    case "HEIC": try encode([still], as: "public.heic")
    case "TIFF": try encode([still], as: "public.tiff")
    case "SVG": svg
    case "PDF": pdf { $0.box(rgb(0xE06020), 20, 20, 160, 60) }
    default: jpegXL
    }
}

private let kinds = ["GIF", "APNG", "HEICS", "WebP", "AVIF animation", "AVIF", "PNG", "JPEG", "HEIC", "TIFF", "SVG", "PDF", "JPEG XL"]

@Suite("Damaged and hostile files", .serialized) struct DamagedFileTests {
    @Test("Files that were cut short are refused", arguments: kinds) func truncated(kind: String) throws {
        let whole = try sample(kind)
        expectSound(try load(whole))
        // The last byte of a PDF or an SVG may be an empty line, and that of a GIF says nothing but "the end".
        let ends = ["PDF", "SVG"].contains(kind) ? [12] : kind == "GIF" ? [2, 16] : [1, 2, 16]
        for length in [0.02, 0.1, 0.3, 0.5, 0.7, 0.9, 0.97].map({ Int(Double(whole.count) * $0) }) + ends.map({ whole.count - $0 }) {
            #expect(throws: IconProblem.unreadable, "\(kind) with \(length) of \(whole.count) bytes") { try load(whole.prefix(length)) }
        }
    }

    @Test("A GIF that only lacks its end mark is complete") func missingEndMark() throws {
        let whole = try sample("GIF")
        #expect(whole.last == 0x3B)
        #expect(try load(whole.dropLast()).images.count == 4)
    }

    @Test("Extra data after the picture does no harm", arguments: ["GIF", "PNG", "JPEG", "HEIC", "AVIF", "TIFF", "WebP"]) func trailingData(kind: String) throws {
        // Phones store video clips and other things there.
        expectSound(try load(sample(kind) + Data((0..<500).map { UInt8($0 % 251) })))
    }

    @Test("A PNG with a wrong checksum is refused") func checksum() throws {
        var file = try sample("PNG")
        let data = try #require(file.range(of: Data("IDAT".utf8)))
        file[data.upperBound + 20] ^= 0x10
        #expect(throws: IconProblem.unreadable) { try load(file) }
    }

    @Test("Random damage never crashes", arguments: kinds) func fuzz(kind: String) throws {
        let whole = try sample(kind)
        var dice = Dice(seed: kind.utf8.reduce(7) { $0 &* 31 &+ UInt64($1) })
        for round in 0..<40 {
            var bad = whole
            for _ in 0..<Int.random(in: 1...6, using: &dice) { bad[Int.random(in: 0..<bad.count, using: &dice)] = UInt8.random(in: 0...255, using: &dice) }
            if round % 5 == 0 { bad.removeSubrange(Int.random(in: 0..<(bad.count / 2), using: &dice)..<(bad.count / 2 + 1)) }
            let background = IconBackground.allCases[round % 3]
            do { expectSound(try load(bad, size: 48, background: background == .remove && round % 2 == 0 ? .keep : background)) }
            catch is IconProblem {}    // anything else would be a mistake
        }
    }

    @Test("Things that aren't pictures are refused, without waiting") func notPictures() throws {
        #expect(throws: IconProblem.unreadable) { try load(Data()) }
        #expect(throws: IconProblem.unreadable) { try load(Data("Just some text".utf8)) }
        #expect(throws: IconProblem.unreadable) { try load(Data("<html><body>A page</body></html>".utf8)) }
        var dice = Dice(seed: 5)
        #expect(throws: IconProblem.unreadable) { try load(Data((0..<5000).map { _ in UInt8.random(in: 0...255, using: &dice) })) }
        try inFolder { folder in
            func open(_ url: URL) throws { _ = try IconLoader.load(url, size: 72, scale: 2, background: .keep) }
            #expect(throws: IconProblem.unreadable) { try open(folder) }
            #expect(throws: IconProblem.unreadable) { try open(folder.appending(path: "missing.gif")) }
            // Nobody writes to this pipe, so reading it would wait forever.
            let pipe = folder.appending(path: "pipe.gif")
            #expect(mkfifo(pipe.path, 0o600) == 0)
            #expect(throws: IconProblem.unreadable) { try open(pipe) }
            #expect(throws: IconProblem.unreadable) { try open(URL(string: "http://127.0.0.1:9/a.gif")!) }
            // A link to a picture is as good as the picture.
            let (real, link) = (folder.appending(path: "a.png"), folder.appending(path: "b.png"))
            try png(draw(20, 20, background: rgb(0xFF0000))).write(to: real)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
            try open(link)
        }
    }

    @Test("Huge files are refused before they are read") func hugeFile() throws {
        try inFolder { folder in
            let url = folder.appending(path: "huge.gif")
            #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
            // Takes no space on disk.
            #expect(truncate(url.path, 5_000_000_000) == 0)
            let time = ContinuousClock().measure { #expect(throws: IconProblem.tooLarge) { try IconLoader.load(url, size: 72, scale: 2, background: .keep) } }
            #expect(time < .seconds(1))
        }
    }

    @Test("Absurd dimensions are refused before anything is decoded") func absurdDimensions() throws {
        let files = [hollowPNG(width: 100_000, height: 100_000), hollowPNG(width: 2_000_000, height: 100), hollowGIF(width: 65535, height: 65535, frames: 1), hollowGIF(width: 5000, height: 5000, frames: 100)]
        for file in files {
            #expect(file.count < 5000)
            let time = ContinuousClock().measure { #expect(throws: IconProblem.tooLarge) { try load(file) } }
            #expect(time < .seconds(1))
        }
    }

    @Test("Both problems can be shown to people") func messages() {
        #expect(!IconProblem.unreadable.message.isEmpty && !IconProblem.tooLarge.message.isEmpty && IconProblem.unreadable.message != IconProblem.tooLarge.message)
    }
}

extension DamagedFileTests {
    @Test func repeatedTIFFTablesAreRefusedBeforeReadingThem() throws {
        func small(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(value >> ($0 * 8) & 255) } }
        let size = 800_000
        var bytes: [UInt8] = [0x49, 0x49, 42, 0] + small(8, 4) + small(80, 2)
        for _ in 0..<80 { bytes += small(273, 2) + small(1, 2) + small(size, 4) + small(0, 4) }
        bytes += [UInt8](repeating: 0, count: size - bytes.count)
        let file = Data(bytes)
        let time = ContinuousClock().measure { #expect(throws: IconProblem.unreadable) { try load(file) } }
        #expect(time < .milliseconds(100))
    }

    @Test func aHugePortraitIsRefusedBeforeDecoding() throws {
        try inFolder { folder in
            let file = folder.appending(path: "idle.png")
            try hollowPNG(width: 14000, height: 14000).write(to: file)
            #expect(throws: IconProblem.tooLarge) { try IconLoader.read(file) }
            #expect(IconLoader.thumbnail(file, side: 640) == nil)
        }
    }
}
