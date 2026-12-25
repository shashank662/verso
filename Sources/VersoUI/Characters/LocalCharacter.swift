import CoreGraphics
import Foundation
import CryptoKit

/// Sheets that stay on this Mac. Choosing one imports a copy, so removing a character leaves the originals alone.
struct LocalCharacter: Identifiable, Sendable {
    let sheets: Controller.SheetSet
    /// The app's own sheets are read-only. Their build dates aren't local edits.
    let isBundled: Bool
    let changed: Date?
    let fingerprint: String?
    let portrait: CGImage?
    let colours: CharacterColours
    var name: String { sheets.name }
    var id: String { name }

    func importedDate(of character: Persona) -> Date? {
        guard !isBundled, character.appearanceName.caseInsensitiveCompare(name) == .orderedSame else { return nil }
        return character.importedAt
    }

    /// Only a copy taken from this folder can be refreshed. Older copies without a
    /// recorded import date are indistinguishable from pictures somebody dropped.
    func needsImport(over known: Persona?) -> Bool {
        guard let known else { return true }
        guard let taken = importedDate(of: known) else { return !isBundled && known.files.isEmpty && known.originalName == nil }
        if let fingerprint, let previous = known.sheetFingerprint { return fingerprint != previous }
        return taken < (changed ?? .distantPast)
    }

    /// Sorted names make this stable across scans and restarts. No picture data is needed.
    private static func revision(of set: Controller.SheetSet) -> (Date?, String) {
        var newest: Date?, hash = SHA256()
        let files = Array(set.sheets.values) + Array(set.rests.values)
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let info = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = info?.contentModificationDate ?? .distantPast
            newest = max(newest ?? .distantPast, date)
            hash.update(data: Data("\(file.lastPathComponent)\0\(info?.fileSize ?? -1)\0\(date.timeIntervalSinceReferenceDate.bitPattern)\0".utf8))
        }
        if let traits = set.traits {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            if let data = try? encoder.encode(traits) { hash.update(data: data) }
        }
        return (newest, Data(hash.finalize()).base64EncodedString())
    }

    private static func portrait(_ idle: URL) -> CGImage? {
        // Vector drawings can take arbitrarily long. Only an explicit import gives them a deadline.
        guard let picture = try? IconLoader.read(idle), picture.source != nil,
              let image = try? IconLoader.thumbnail(picture, side: 640), var pixels = SpriteSheet.Pixels(image),
              SpriteSheet.removeBackdrop(&pixels) || SpriteSheet.isCutOut(pixels) else { return nil }
        SpriteSheet.removeLines(&pixels)
        guard let grid = try? SpriteSheet.layout(pixels) else { return nil }
        return SpriteSheet.cut(pixels, grid).first
    }

    /// A half-written picture, a failed listing or a folder beyond the scan limit
    /// is no reason to let go of the last good colours.
    static func refresh(_ pin: CharacterTheme, from found: [LocalCharacter], in folder: URL, bundled: URL?) -> CharacterTheme? {
        func missing(in root: URL) -> Bool {
            var info = stat()
            return lstat(root.appending(component: pin.name).path, &info) != 0 && errno == ENOENT
        }
        let guest = found.first { $0.name == pin.name && $0.portrait != nil }
        if guest?.isBundled ?? true, !missing(in: folder) { return pin }
        if let guest { return CharacterTheme(name: guest.name, colours: guest.colours) }
        if let bundled, !missing(in: bundled) { return pin }
        return nil
    }

    /// A usable personal folder takes precedence over a default with the same name.
    static func inFolder(_ folder: URL, bundled: URL? = nil, known: [LocalCharacter] = [], saved: Set<String> = []) -> [LocalCharacter] {
        var seen: Set<String> = [Persona.spider.lowercased()]
        func read(_ directory: URL, isBundled: Bool) -> [LocalCharacter] {
            Controller.sheetSets(in: directory, childrenOnly: true).compactMap { set in
                let key = set.name.lowercased()
                guard !seen.contains(key), let idle = set.sheets[.idle] else { return nil }
                let (changed, fingerprint): (Date?, String?) = isBundled ? (nil, nil) : revision(of: set)
                let same = known.first { $0.sheets == set && $0.fingerprint == fingerprint && $0.isBundled == isBundled }
                let image = same?.portrait ?? portrait(idle)
                // A damaged idle is worth reporting to someone who already has this character.
                guard image != nil || (!isBundled && saved.contains(key)) else { return nil }
                seen.insert(key)
                let colours = same?.colours ?? (image.map(CharacterColours.sample) ?? .quiet)
                    .applying(CharacterTraits.named(set.name)).applying(set.traits)
                return LocalCharacter(sheets: set, isBundled: isBundled, changed: changed, fingerprint: fingerprint, portrait: image, colours: colours)
            }
        }
        var characters = read(folder, isBundled: false)
        if let bundled { characters += read(bundled, isBundled: true) }
        return characters.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
