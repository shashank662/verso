import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A copy ready to file. No file URL, formatting or pasteboard object comes along.
public struct Copied: Sendable {
    public enum Kind: String, Sendable { case text, code, link, image }
    public static let textLimit = 1024 * 1024, pictureLimit = 25 * 1024 * 1024

    public static let tiffLimit = 250 * 1024 * 1024, pixelLimit = 50_000_000

    public let kind: Kind
    public let text: String
    public let language: String?
    public let app, bundleID: String?
    public let picture: Data?
    public let format: UTType?
    public let width, height: Int?

    public init?(text: String, fileNames: Bool = false, app: String? = nil, bundleID: String? = nil) {
        guard text.utf8.count <= Self.textLimit, !text.allSatisfy(\.isWhitespace), !text.utf8.contains(0), !Self.containsSecret(text) else { return nil }
        switch fileNames ? .text : CodeKind.guess(text) {
        case .text: (kind, language) = (.text, nil)
        case .link: (kind, language) = (.link, nil)
        case .code(let guess): (kind, language) = (.code, guess.rawValue)
        }
        self.text = text
        (self.app, self.bundleID) = (app, bundleID)
        (picture, format, width, height) = (nil, nil, nil, nil)
    }

    public init?(picture data: Data, app: String? = nil, bundleID: String? = nil) {
        guard let header = Self.header(data), !Task.isCancelled,
              let image = CGImageSourceCreateImageAtIndex(header.source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(header.source, 0) == .statusComplete, !Task.isCancelled else { return nil }
        if header.type == .tiff {
            let png = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), png.length <= Self.pictureLimit else { return nil }
            (picture, format) = (png as Data, .png)
        } else {
            (picture, format) = (data, header.type)
        }
        (width, height) = (image.width, image.height)
        (kind, text, language) = (.image, "", nil)
        (self.app, self.bundleID) = (app, bundleID)
    }

    /// Vision also accepts data directly, so it needs the same check before decoding anything.
    static func header(_ data: Data) -> (source: CGImageSource, type: UTType)? {
        guard data.count <= tiffLimit,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let name = CGImageSourceGetType(source) as String?, let type = UTType(name),
              [.png, .jpeg, .heic, .tiff].contains(type), type == .tiff || data.count <= pictureLimit,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              fits(width: w, height: h) else { return nil }
        return (source, type)
    }

    static func fits(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= pixelLimit / height
    }
}
