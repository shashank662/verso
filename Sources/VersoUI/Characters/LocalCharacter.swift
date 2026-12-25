import CoreGraphics
import Foundation

/// Sheets that stay on this Mac. Choosing one imports a copy, so removing a character leaves the originals alone.
struct LocalCharacter: Identifiable, Sendable {
    let sheets: Controller.SheetSet
    /// The app's own sheets are read-only. Their build dates aren't local edits.
    let isBundled: Bool
    let changed: Date?
    let portrait: CGImage
    var name: String { sheets.name }
    var id: String { name }

    /// A default can be chosen for the first time, but never replaces a saved character.
    func needsImport(over known: Persona?, in icons: URL) -> Bool {
        guard let known else { return true }
        guard !isBundled else { return false }
        // Older imports only had the creation date of the idle picture.
        let taken = known.importedAt ?? known.file.flatMap { try? icons.appending(path: $0).resourceValues(forKeys: [.creationDateKey]).creationDate }
        return taken.map { $0 < (changed ?? .distantPast) } ?? true
    }

    /// A usable personal folder takes precedence over a default with the same name.
    static func inFolder(_ folder: URL, bundled: URL? = nil, known: [LocalCharacter] = []) -> [LocalCharacter] {
        var seen: Set<String> = [Persona.spider.lowercased()]
        func read(_ directory: URL, isBundled: Bool) -> [LocalCharacter] {
            Controller.sheetSets(in: directory, childrenOnly: true).compactMap { set in
                let key = set.name.lowercased()
                guard !seen.contains(key), let idle = set.sheets[.idle] else { return nil }
                let changed = isBundled ? nil : (Array(set.sheets.values) + Array(set.rests.values)).compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
                if let same = known.first(where: { $0.sheets == set && $0.changed == changed && $0.isBundled == isBundled }) {
                    seen.insert(key)
                    return same
                }
                guard let image = IconLoader.thumbnail(idle, side: 640),
                      var pixels = SpriteSheet.Pixels(image), SpriteSheet.removeBackdrop(&pixels) || SpriteSheet.isCutOut(pixels) else { return nil }
                SpriteSheet.removeLines(&pixels)
                guard let grid = try? SpriteSheet.layout(pixels), let portrait = SpriteSheet.cut(pixels, grid).first else { return nil }
                seen.insert(key)
                return LocalCharacter(sheets: set, isBundled: isBundled, changed: changed, portrait: portrait)
            }
        }
        var characters = read(folder, isBundled: false)
        if let bundled { characters += read(bundled, isBundled: true) }
        return characters.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
