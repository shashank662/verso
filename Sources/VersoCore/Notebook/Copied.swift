import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A copy ready to file. The pasteboard object stays with its reader.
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
    public private(set) var formats = CopyFormats()
    public let width, height: Int?

    public init?(text: String, fileNames: Bool = false, formats: CopyFormats = .init(), app: String? = nil, bundleID: String? = nil) {
        guard text.utf8.count <= Self.textLimit, !text.allSatisfy(\.isWhitespace), !text.utf8.contains(0), !Self.containsSecret(text) else { return nil }
        self.formats = formats
        switch fileNames || !formats.files.isEmpty ? .text : CodeKind.guess(text) {
        case .text: (kind, language) = (.text, nil)
        case .link: (kind, language) = (.link, nil)
        case .code(let guess): (kind, language) = (.code, guess.rawValue)
        }
        self.text = text
        (self.app, self.bundleID) = (app, bundleID)
        (picture, format, width, height) = (nil, nil, nil, nil)
    }

    public init?(picture data: Data, app: String? = nil, bundleID: String? = nil) {
        self.init(picture: data, app: app, bundleID: bundleID, tooLarge: {})
    }

    package init?(picture data: Data, app: String?, bundleID: String?, tooLarge: () -> Void) {
        guard let header = Self.header(data, tooLarge: tooLarge), !Task.isCancelled,
              let image = CGImageSourceCreateImageAtIndex(header.source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(header.source, 0) == .statusComplete, !Task.isCancelled else { return nil }
        if header.type == .tiff {
            let png = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            guard png.length <= Self.pictureLimit else { tooLarge(); return nil }
            (picture, format) = (png as Data, .png)
        } else {
            (picture, format) = (data, header.type)
        }
        (width, height) = (image.width, image.height)
        (kind, text, language) = (.image, "", nil)
        (self.app, self.bundleID) = (app, bundleID)
    }

    /// Vision also accepts data directly, so it needs the same check before decoding anything.
    static func header(_ data: Data, tooLarge: () -> Void = {}) -> (source: CGImageSource, type: UTType)? {
        guard data.count <= tiffLimit else { tooLarge(); return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let name = CGImageSourceGetType(source) as String?, let type = UTType(name),
              [.png, .jpeg, .heic, .tiff].contains(type) else { return nil }
        guard type == .tiff || data.count <= pictureLimit else { tooLarge(); return nil }
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        guard fits(width: w, height: h) else { tooLarge(); return nil }
        return (source, type)
    }

    static func fits(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= pixelLimit / height
    }
}
