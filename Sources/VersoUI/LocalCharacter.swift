import CoreGraphics
import Foundation

/// Sheets that stay on this Mac. Choosing one imports a copy, so removing a character leaves the originals alone.
struct LocalCharacter: Identifiable, Sendable {
    let sheets: Controller.SheetSet
    let portrait: CGImage
    var name: String { sheets.name }
    var id: String { name }

    static func inFolder(_ folder: URL) -> [LocalCharacter] {
        var seen = Set(Cast.allCases.map { $0.name.lowercased() } + [Persona.spider.lowercased()])
        return Controller.sheetSets(in: folder, childrenOnly: true).compactMap { set in
            // A folder of extra moves must never be applied to the current character by mistake.
            guard let idle = set.sheets[.idle], !seen.contains(set.name.lowercased()),
                  let image = IconLoader.thumbnail(idle, side: 640),
                  var pixels = SpriteSheet.Pixels(image), SpriteSheet.removeBackdrop(&pixels) else { return nil }
            SpriteSheet.removeLines(&pixels)
            guard let grid = SpriteSheet.grid(of: pixels), let portrait = SpriteSheet.cut(pixels, grid).first else { return nil }
            seen.insert(set.name.lowercased())
            return LocalCharacter(sheets: set, portrait: portrait)
        }
    }
}
