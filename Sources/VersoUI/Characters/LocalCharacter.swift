import CoreGraphics
import Foundation

/// Sheets that stay on this Mac. Choosing one imports a copy, so removing a character leaves the originals alone.
struct LocalCharacter: Identifiable, Sendable {
    let sheets: Controller.SheetSet
    /// When any of its sheets was last changed.
    let changed: Date?
    let portrait: CGImage
    var name: String { sheets.name }
    var id: String { name }

    /// Settings look every time they open. Whoever is `known` and hasn't changed isn't cut out again.
    static func inFolder(_ folder: URL, known: [LocalCharacter] = []) -> [LocalCharacter] {
        var seen: Set<String> = [Persona.spider.lowercased()]
        return Controller.sheetSets(in: folder, childrenOnly: true).compactMap { set in
            // A folder of extra moves must never be applied to the current character by mistake.
            guard let idle = set.sheets[.idle], !seen.contains(set.name.lowercased()) else { return nil }
            let changed = (Array(set.sheets.values) + Array(set.rests.values)).compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
            if let same = known.first(where: { $0.sheets == set && $0.changed == changed }) { seen.insert(set.name.lowercased()); return same }
            guard let image = IconLoader.thumbnail(idle, side: 640),
                  var pixels = SpriteSheet.Pixels(image), SpriteSheet.removeBackdrop(&pixels) else { return nil }
            SpriteSheet.removeLines(&pixels)
            guard let grid = SpriteSheet.grid(of: pixels), let portrait = SpriteSheet.cut(pixels, grid).first else { return nil }
            seen.insert(set.name.lowercased())
            return LocalCharacter(sheets: set, changed: changed, portrait: portrait)
        }
    }
}
