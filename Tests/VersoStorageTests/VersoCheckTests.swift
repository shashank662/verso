import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import VersoCore

@MainActor
final class VersoCheckTests: HomeTest {
    private func run(_ arguments: String...) throws -> (status: Int32, out: String, err: String) {
        let tool = try versoCommand().deletingLastPathComponent().appending(path: "VersoCheck")
        return try launch(tool, arguments, environment: ["VERSO_HOME": home.root.path])
    }

    @Test func onlyHelpAndValidCommandsSucceed() throws {
        #expect(try run().status == 0)
        #expect(try run("--help").status == 0)
        #expect(try run("names").out.contains("done"))
        #expect(try run("drvie").status != 0)
        #expect(try run("check").status != 0)
    }

    @Test func validatesTheWholeSelectionBeforeAnyJourney() throws {
        // Placement only checks arithmetic and never creates windows.
        for names in ["", "   ", "noSuchJourney", "placement,noSuchJourney", ",placement", "placement,", "placement,,placement"] {
            let result = try run("drive", names)
            #expect(result.status != 0 && !result.out.contains(" checks,"), "\(names) → \(result.out)")
        }
        #expect(try run("drive", "placement", "noSuchJourney").status != 0)
        let valid = try run("drive", "placement")
        #expect(valid.status == 0 && valid.out.contains("checks, 0 failed"))
    }

    /// A blink with no other movement. Checking it really would write a preview.
    private func sheet() throws -> URL {
        let url = file("idle.png")
        let context = try #require(CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
        for i in 0..<7 {
            let x = i % 4 * 300 + 150, y = i < 4 ? 360 : 60
            context.setFillColor(CGColor(gray: 0.8, alpha: 1))
            context.fillEllipse(in: CGRect(x: x - 65, y: y, width: 130, height: 180))
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
            let height = i == 6 ? 2 : i == 5 ? 8 : 14
            for side in [-20, 20] { context.fill(CGRect(x: x + side - 5, y: y + 110, width: 10, height: height)) }
        }
        let png = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(png, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(png))
        return url
    }

    @Test func unknownSheetNamesPointToTheGuide() throws {
        let result = try run("check", file("preview").path, file("unknown.png").path)
        #expect(result.status != 0 && result.out.contains("docs/characters.md"))
    }

    @Test func protectsTheOriginalEvenThroughLinks() throws {
        let source = try sheet(), original = try Data(contentsOf: source), fm = FileManager.default
        let alias = file("linked folder"), preview = file("preview"), target = preview.appending(path: "idle.png")
        try fm.createSymbolicLink(at: alias, withDestinationURL: home.root)
        for folder in [home.root, alias, file("missing/..")] {
            #expect(try run("check", folder.path, source.path).status != 0)
            #expect(try Data(contentsOf: source) == original)
        }
        try fm.createDirectory(at: preview, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: target, withDestinationURL: source)
        #expect(try run("check", preview.path, source.path).status != 0)
        try fm.removeItem(at: target)
        try fm.linkItem(at: source, to: target)
        #expect(try run("check", preview.path, source.path).status != 0)
        try fm.removeItem(at: target)
        #expect(try Data(contentsOf: source) == original)
        #expect(try run("check", preview.path, source.path).status == 0)
        #expect(try Data(contentsOf: target) != original)
    }

    @Test func aLaterCollisionStopsTheWholeBatch() throws {
        let source = try sheet(), preview = file("preview"), other = file("rakhi.rest.png")
        let fm = FileManager.default
        try fm.createDirectory(at: preview, withIntermediateDirectories: true)
        try fm.copyItem(at: source, to: other)
        // The second preview would replace the first input, even though the two inputs are different.
        try fm.linkItem(at: source, to: preview.appending(path: "rakhi-rest.png"))
        let result = try run("check", preview.path, source.path, other.path)
        #expect(result.status != 0 && !result.out.contains("REDO"))
        #expect(!fm.fileExists(atPath: preview.appending(path: "idle.png").path))
    }

    @Test func otherPreviewCommandsCheckBeforeReadingOrWriting() throws {
        let source = file("resting.png"), alias = file("check-idle.png")
        try Data("original".utf8).write(to: source)
        try FileManager.default.linkItem(at: source, to: alias)
        let results = try [
            run("sheet", source.path, "idle", home.root.path),
            run("rest", source.path, home.root.path),
            run("outfit", alias.path, source.path, source.path),
            run("strip", alias.path, source.path, source.path),
            run("moves", alias.path, source.path),
        ]
        for result in results {
            #expect(result.status != 0 && result.out.contains("would replace an original"))
        }
        #expect(try Data(contentsOf: source) == Data("original".utf8))
    }
}
