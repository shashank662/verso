import CoreText
import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import VersoCore

struct PictureWordsTests {
    @Test func limitsAndFormats() throws {
        let image = draw(160, 80, background: rgb(0x535353))
        for type in [UTType.png, .jpeg, .heic, .tiff] {
            let original = try encode([image], as: type.identifier)
            let copy = try #require(Copied(picture: original))
            #expect(copy.kind == .image && copy.width == 160 && copy.height == 80)
            #expect(copy.format == (type == .tiff ? .png : type))
            if type == .tiff { #expect(copy.picture?.starts(with: [137, 80, 78, 71]) == true) }
            else { #expect(copy.picture == original) }
        }
        #expect(Copied(picture: Data([1, 2, 3])) == nil)
        #expect(Copied.fits(width: 10_000, height: 5000))
        #expect(!Copied.fits(width: 10_000, height: 5001))
        #expect(!Copied.fits(width: Int.max, height: Int.max))
        #expect(Copied.header(hollowPNG(width: 10_000, height: 5001)) == nil)
        var large = try png(image)
        large.count = Copied.pictureLimit + 1
        #expect(Copied.header(large) == nil)
        var tiff = try encode([image], as: UTType.tiff.identifier)
        tiff.count = Copied.pictureLimit + 1
        let converted = try #require(Copied(picture: tiff))
        #expect(converted.format == .png && (converted.picture?.count ?? Int.max) <= Copied.pictureLimit)
    }

    @Test func onThisMac() async throws {
        let image = draw(900, 220, background: rgb(0xffffff)) { context in
            context.translateBy(x: 0, y: 220)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = CGPoint(x: 50, y: 70)
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 96, nil)
            let words = NSAttributedString(string: "Green Notebook", attributes: [.init(kCTFontAttributeName as String): font])
            CTLineDraw(CTLineCreateWithAttributedString(words), context)
        }
        let data = try png(image)
        let text = await PictureWords(lowPower: { false }).read(data)
        #expect(text?.lowercased().contains("notebook") == true)
    }

    @Test func aKeyBeyondThePreviewSuppressesAllRecognisedWords() async throws {
        let data = try encode([draw(90, 40)], as: "public.png")
        let reader = PictureWords(lowPower: { false }) { _ in
            String(repeating: "x", count: 4010) + "\nntn_" + String(repeating: "X", count: 43)
        }
        #expect(await reader.read(data) == "")
    }

    @Test func readsOneAtATime() async throws {
        let data = try png(draw(10, 10)), busy = Mutex(false)
        let words = PictureWords(lowPower: { false }) { _ in
            dispatchPrecondition(condition: .notOnQueue(.main))
            let overlap = busy.withLock { let old = $0; $0 = true; return old }
            #expect(!overlap)
            defer { busy.withLock { $0 = false } }
            await Task.yield()
            return String(repeating: "🙂", count: 4001)
        }
        async let first = words.read(data)
        async let second = words.read(data)
        let pair = await (first, second)
        #expect(pair.0?.count == 4000 && pair.1?.count == 4000)
    }

    @Test func skipsAndCancels() async throws {
        let data = try png(draw(10, 10))
        let saving = PictureWords(lowPower: { true }) { _ in Issue.record("Read while saving power"); return "" }
        #expect(await saving.read(data) == nil)
        let begun = AsyncStream<Void>.makeStream(), waiting = AsyncStream<Void>.makeStream()
        let reader = PictureWords(lowPower: { false }) { _ in
            begun.continuation.finish()
            for await _ in waiting.stream {}
            return "late"
        }
        let task = Task { await reader.read(data) }
        for await _ in begun.stream {}
        task.cancel()
        #expect(await task.value == nil)
    }
}
