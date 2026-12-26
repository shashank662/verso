import SwiftUI
import VersoCore

struct NotebookPicture: View {
    let desk: NotebookDesk, id: NotebookHit.ID, pixels: Int
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 5))
            } else if failed {
                Text("Picture unavailable").font(Theme.small)
            } else { ProgressView().controlSize(.mini) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: id) {
            image = nil
            failed = false
            let key = "\(id)-\(pixels)" as NSString
            if let cached = desk.thumbnails.object(forKey: key) { image = cached; return }
            do {
                let data = try await desk.picture(id)
                try Task.checkCancellation()
                let result = await Self.thumbnail(data, pixels)
                guard !Task.isCancelled else { return }
                if let result {
                    if pixels < 1000 { desk.thumbnails.setObject(result, forKey: key, cost: result.bytesPerRow * result.height) }
                    image = result
                } else { failed = true }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    @concurrent static func thumbnail(_ data: Data, _ pixels: Int) async -> CGImage? {
        guard data.count <= Copied.pictureLimit, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= Copied.pixelLimit / h else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary)
    }
}

extension CodeKind.Language {
    var title: String {
        switch self {
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .cpp: "C++"
        case .sql, .json, .yaml, .html, .xml, .css: rawValue.uppercased()
        default: rawValue.capitalized
        }
    }
}

struct LanguageMenu: View {
    var name = "Language"
    let choose: (CodeKind.Language?) -> Void
    var body: some View {
        Menu(name) {
            Button("Plain text") { choose(nil) }
            ForEach(CodeKind.Language.allCases, id: \.self) { language in Button(language.title) { choose(language) } }
        }
    }
}

struct CodeSample: View {
    let text: String, language: CodeKind.Language
    @State private var marks: [CodeColour.Mark] = []

    private var painted: AttributedString {
        var result = AttributedString(text)
        let colors = Look.shared.shades
        for mark in marks {
            guard let range = Range(mark.range, in: result) else { continue }
            result[range].foregroundColor = switch mark.role {
            case .comment: colors.ink2
            case .string: colors.good
            case .number: colors.warn
            case .keyword: colors.hues[0]
            case .name: colors.hues[1]
            }
        }
        return result
    }

    var body: some View {
        Text(painted).font(Theme.code).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: language) {
                let ranges = await Task.detached { CodeColour.scan(text, language: language) }.value
                if !Task.isCancelled { marks = ranges }
            }
    }
}
