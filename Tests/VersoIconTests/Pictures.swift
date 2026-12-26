import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import VersoUI

/// Gives a test a folder of its own, which is gone afterwards.
func inFolder<T>(_ body: (URL) throws -> T) throws -> T {
    let folder = FileManager.default.temporaryDirectory.appending(path: "verso-icon-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(folder)
}

/// Loads a picture that only exists in memory, the way the app would from disk.
func load(_ data: Data, size: CGFloat = 72, scale: CGFloat = 1, background: IconBackground = .keep, cartoon: Bool = false) throws -> IconFrames {
    try inFolder { folder in
        let url = folder.appending(path: "picture")
        try data.write(to: url)
        return try IconLoader.load(url, size: size, scale: scale, background: background, cartoon: cartoon)
    }
}

// MARK: Drawing

func rgb(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
}

/// Coordinates start at the top left. Without a background, whatever isn't painted stays see-through.
func draw(_ width: Int, _ height: Int, background: CGColor? = nil, _ paint: (CGContext) -> Void = { _ in }) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: (background == nil ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    if let background { context.setFillColor(background); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
    paint(context)
    return context.makeImage()!
}

extension CGContext {
    func disc(_ colour: CGColor, _ x: Double, _ y: Double, _ radius: Double) {
        setFillColor(colour)
        fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
    }

    func box(_ colour: CGColor, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        setFillColor(colour)
        fill(CGRect(x: x, y: y, width: width, height: height))
    }

    /// Specks of random brightness, always the same ones.
    func noise(_ width: Int, _ height: Int, strength: Double, step: Int = 1) {
        var random = Dice(seed: 11)
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                box(CGColor(gray: Bool.random(using: &random) ? 1 : 0, alpha: Double.random(in: 0...strength, using: &random)), Double(x), Double(y), Double(step), Double(step))
            }
        }
    }
}

/// Random numbers that are the same on every run, so that a failure can be repeated.
struct Dice: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: Looking at the result

/// The pixels of a picture, from the top left, with the colour multiplied by alpha.
struct Pixels {
    struct Pixel: Equatable {
        var r: Int, g: Int, b: Int, a: Int
        func isNear(_ hex: Int, within limit: Int = 24) -> Bool { max(abs(r - (hex >> 16 & 255)), abs(g - (hex >> 8 & 255)), abs(b - (hex & 255))) <= limit && a > 250 }
        var brightness: Int { (r * 3 + g * 6 + b) / 10 }
    }

    let width: Int, height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) {
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { memory in
            let context = CGContext(data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    subscript(x: Int, y: Int) -> Pixel {
        let i = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return Pixel(r: Int(bytes[i]), g: Int(bytes[i + 1]), b: Int(bytes[i + 2]), a: Int(bytes[i + 3]))
    }

    /// 0 to 1 from the top left.
    func at(_ x: Double, _ y: Double) -> Pixel { self[Int(x * Double(width - 1) + 0.5), Int(y * Double(height - 1) + 0.5)] }

    private func pixel(_ i: Int) -> Pixel { Pixel(r: Int(bytes[i]), g: Int(bytes[i + 1]), b: Int(bytes[i + 2]), a: Int(bytes[i + 3])) }
    var all: [Pixel] { stride(from: 0, to: bytes.count, by: 4).map(pixel) }

    /// The part anyone can see. nil when there is nothing.
    var visible: (left: Int, top: Int, right: Int, bottom: Int)? {
        var found: (left: Int, top: Int, right: Int, bottom: Int)?
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 8 {
                let old = found ?? (x, y, x, y)
                found = (min(old.left, x), min(old.top, y), max(old.right, x), max(old.bottom, y))
            }
        }
        return found
    }
}

/// What every result must look like, however strange the file was.
func expectSound(_ icon: IconFrames, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(!icon.images.isEmpty && icon.images.count == icon.durations.count, sourceLocation: sourceLocation)
    #expect(icon.images.allSatisfy { $0.width == icon.images[0].width && $0.height == icon.images[0].height }, sourceLocation: sourceLocation)
    #expect(icon.durations.allSatisfy { $0.isFinite && $0 >= 0 }, sourceLocation: sourceLocation)
    #expect(icon.images.count <= 90 && icon.images.reduce(0) { $0 + $1.bytesPerRow * $1.height } <= 16 * 1024 * 1024, sourceLocation: sourceLocation)
    #expect(icon.images.contains { Pixels($0).visible != nil }, "nobody would find this icon again", sourceLocation: sourceLocation)
}

// MARK: Files

/// Writes a file with ImageIO. `delays` make it an animation.
///
/// Its HEIC encoder needs a thread of Swift's shared pool, so no lock may make other tests wait here: they would hold them all.
func encode(_ images: [CGImage], as type: String, delays: [Double]? = nil, quality: Double = 1, orientation: Int = 1) throws -> Data {
    let data = NSMutableData()
    let target = try #require(CGImageDestinationCreateWithData(data, type as CFString, images.count, nil))
    let dictionary = ["com.compuserve.gif": "{GIF}", "public.png": "{PNG}", "public.heics": "{HEICS}"][type]
    if let dictionary, delays != nil { CGImageDestinationSetProperties(target, [dictionary: ["LoopCount": 0]] as CFDictionary) }
    for (index, image) in images.enumerated() {
        // It can't write AVIF without loss.
        var about: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: type == "public.avif" ? min(quality, 0.9) : quality]
        if orientation != 1 { about[kCGImagePropertyOrientation as String] = orientation }
        if let dictionary, let delays { about[dictionary] = ["DelayTime": delays[index], "UnclampedDelayTime": delays[index]] }
        CGImageDestinationAddImage(target, image, about as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(target), "ImageIO could not write \(type)")
    return data as Data
}

func gif(_ images: [CGImage], _ delays: [Double]) throws -> Data { try encode(images, as: "com.compuserve.gif", delays: delays) }
func png(_ image: CGImage) throws -> Data { try encode([image], as: "public.png") }

private func big(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
private func small(_ value: Int, bytes: Int) -> Data { Data((0..<bytes).map { UInt8(value >> ($0 * 8) & 255) }) }

/// A PNG that claims to be of this size and holds next to nothing.
func hollowPNG(width: Int, height: Int) -> Data {
    func part(_ name: String, _ body: Data) -> Data {
        let content = Data(name.utf8) + body
        var sum = ~UInt32(0)
        for byte in content { sum ^= UInt32(byte); for _ in 0..<8 { sum = sum & 1 == 1 ? 0xEDB88320 ^ sum >> 1 : sum >> 1 } }
        return big(body.count) + content + big(Int(~sum))
    }
    return Data([137, 80, 78, 71, 13, 10, 26, 10]) + part("IHDR", big(width) + big(height) + Data([8, 6, 0, 0, 0])) + part("IDAT", Data([0x78, 0x9C, 3, 0, 0, 0, 0, 1])) + part("IEND", Data())
}

/// A GIF of this size whose frames each change a single pixel, so it is tiny on disk however large it claims to be.
func hollowGIF(width: Int, height: Int, frames: Int) -> Data {
    var data = Data("GIF89a".utf8) + small(width, bytes: 2) + small(height, bytes: 2) + Data([0x80, 0, 0, 0, 0, 0, 255, 255, 255])
    for _ in 0..<frames {
        data += Data([0x21, 0xF9, 4, 0, 10, 0, 0, 0, 0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0])
    }
    return data + Data([0x3B])
}

/// An animated WebP with one plain colour per frame. ImageIO can't write WebP, but a lossless picture of a single colour fits in 13 bytes.
func webp(_ colours: [Int], delays: [Int], width: Int = 40, height: Int = 30) -> Data {
    func part(_ name: String, _ body: Data) -> Data { Data(name.utf8) + small(body.count, bytes: 4) + body + (body.count % 2 == 1 ? Data([0]) : Data()) }
    let frames = zip(colours, delays).map { colour, delay in
        var bits: [Int] = []
        func write(_ value: Int, _ count: Int) { bits += (0..<count).map { value >> $0 & 1 } }
        write(width - 1, 14); write(height - 1, 14); write(0, 1); write(0, 3)
        write(0, 1); write(0, 1); write(0, 1)
        // One code of a single symbol each for green, red, blue, alpha and distance.
        for symbol in [colour >> 8 & 255, colour >> 16 & 255, colour & 255, 255, 0] { write(1, 1); write(0, 1); write(1, 1); write(symbol, 8) }
        let packed = stride(from: 0, to: bits.count, by: 8).map { start in UInt8(bits[start..<min(start + 8, bits.count)].enumerated().reduce(0) { $0 | $1.element << $1.offset }) }
        return part("ANMF", small(0, bytes: 6) + small(width - 1, bytes: 3) + small(height - 1, bytes: 3) + small(delay, bytes: 3) + Data([2]) + part("VP8L", Data([0x2F] + packed)))
    }
    let body = Data("WEBP".utf8) + part("VP8X", Data([2, 0, 0, 0]) + small(width - 1, bytes: 3) + small(height - 1, bytes: 3)) + part("ANIM", small(0, bytes: 6)) + frames.reduce(Data(), +)
    return Data("RIFF".utf8) + small(body.count, bytes: 4) + body
}

/// Red, green and blue for 0.2 seconds each, 64 by 48. ImageIO can only write AVIF stills, so this one was made elsewhere.
let avifAnimation = Data(base64Encoded: """
    AAAALGZ0eXBhdmlzAAAAAGF2aXNhdmlmbXNmMWlzbzhtaWYxbWlhZk1BMUIAAAD5bWV0YQAAAAAAAAAvaGRscgAAAAAAAAAAcGljdAAAAAAAAAAAAAAAAFBpY3R1cmVIYW5kbGVyAAAA\
    AA5waXRtAAAAAAABAAAAHmlsb2MAAAAARAAAAQABAAAAAQAAA/sAAAAlAAAAKGlpbmYAAAAAAAEAAAAaaW5mZQIAAAAAAQAAYXYwMUNvbG9yAAAAAGppcHJwAAAAS2lwY28AAAAUaXNw\
    ZQAAAAAAAABAAAAAMAAAABBwaXhpAAAAAAMICAgAAAAMYXYxQ4EADAAAAAATY29scm5jbHgAAgACAAIAAAAAF2lwbWEAAAAAAAAAAQABBAECgwQAAALObW9vdgAAAGxtdmhkAAAAAAAA\
    AAAAAAAAAAAD6AAAAlgAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAlp0cmFrAAAA\
    aHRraGQBAAADAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAAf/////////8AAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAEAAAAAwAAAAAAAk\
    ZWR0cwAAABxlbHN0AAAAAQAAAAEAAAJYAAAAAAABAAAAAAHGbWRpYQAAACBtZGhkAAAAAAAAAAAAAAAAAAAoAAAAGABVxAAAAAAAL2hkbHIAAAAAAAAAAHBpY3QAAAAAAAAAAAAAAABQ\
    aWN0dXJlSGFuZGxlcgAAAAFvbWluZgAAABR2bWhkAAAAAQAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAABL3N0YmwAAACcc3RzZAAAAAAAAAABAAAA\
    jGF2MDEAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAQAAwAEgAAABIAAAAAAAAAAEWTGF2YzYzLjEuMTAyIGxpYnN2dGF2MQAAAAAAAAAAAAAY//8AAAAMYXYxQ4EADAAAAAAKZmllbAEA\
    AAAAEHBhc3AAAAABAAAAAQAAABBjY3N0AAAAAHwAAAAAAAAYc3R0cwAAAAAAAAABAAAAAwAACAAAAAAUc3RzcwAAAAAAAAABAAAAAQAAAA9zZHRwAAAAACAYEAAAABxzdHNjAAAAAAAA\
    AAEAAAABAAAAAwAAAAEAAAAgc3RzegAAAAAAAAAAAAAAAwAAACUAAAA4AAAAAwAAABRzdGNvAAAAAAAAAAEAAAP7AAAAaG1kYXQKCwIAAAVVf7xq+QBAMhYQAKGAGGCCCAAQAK04ws23\
    pANilAJAMhsoAgBAAAA9aQBRQggQADAAGCEhMtOx201NxfAyGTACAAAASTtAAAAEACMAABiPYJw5vpH3KMAaAZg=
    """)!

/// The smallest useful JPEG XL: one by two pixels, black.
let jpegXL = Data(base64Encoded: "/woIAAAMABKIAgC4AF3lEgAAFSqjjBu8nOv58kOHxbSN6wxttW1hSaLIODZJJ3BIEkkaoCUzGM6qJAE=")!

let svg = Data("""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><rect x="20" y="20" width="160" height="60" fill="#7a4be0"/><circle cx="60" cy="50" r="18" fill="#ffd15c"/></svg>
    """.utf8)

func pdf(_ width: Double = 200, _ height: Double = 100, _ paint: (CGContext) -> Void) -> Data {
    let data = NSMutableData()
    var page = CGRect(x: 0, y: 0, width: width, height: height)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &page, nil)!
    context.beginPDFPage(nil)
    paint(context)
    context.endPDFPage()
    context.closePDF()
    return data as Data
}
