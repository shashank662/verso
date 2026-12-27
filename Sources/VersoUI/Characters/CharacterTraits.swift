import Foundation

/// Only recognised choices travel with the pictures. A typo in one field needn't discard the others.
struct CharacterTraits: Codable, Equatable, Sendable {
    enum Trail: String, Codable { case leaf, flare, ember, web, bolt, goldBolt, blueBolt, ring, blueRing, wing, star, goldStar, chip, drop, cut, gem }
    enum Carry: String, Codable { case swing, suit }
    var farewell: Trail?
    var carry: Carry?
    var ground: UInt32?
    var accent: UInt32?

    /// A newer version may have given a character a move this one doesn’t know yet.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        farewell = try? fields.decode(Trail.self, forKey: .farewell)
        carry = try? fields.decode(Carry.self, forKey: .carry)
        ground = try fields.decodeIfPresent(UInt32.self, forKey: .ground)
        accent = try fields.decodeIfPresent(UInt32.self, forKey: .accent)
    }

    private init?(_ fields: [String: Any]) {
        func hex(_ key: String) -> UInt32? {
            guard let colours = fields["colours"] as? [String: Any], let value = colours[key] as? String,
                  value.utf8.count == 7, value.first == "#", value.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
            return UInt32(value.dropFirst(), radix: 16)
        }
        ground = hex("ground")
        accent = hex("accent")
        farewell = (fields["farewell"] as? String).flatMap(Trail.init)
        carry = (fields["carry"] as? String).flatMap(Carry.init)
        if farewell == nil, carry == nil, ground == nil, accent == nil { return nil }
    }

    static func read(in folder: URL) -> CharacterTraits? {
        guard let data = try? IconLoader.bytes(folder.appending(path: "character.json"), limit: 4096),
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return CharacterTraits(fields)
    }

    /// Signed resources for the app, the same files in the checkout for SwiftPM tools and tests.
    static let defaults: [String: CharacterTraits] = {
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let folder = Bundle.main.resourceURL else { return [:] }
            return defaults(in: folder)
        }
        #if DEBUG
        return defaults(in: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Support").standardizedFileURL)
        #else
        return defaults(in: URL(filePath: "Support"))
        #endif
    }()

    static func defaults(in folder: URL) -> [String: CharacterTraits] {
        func read(_ name: String) -> [String: CharacterTraits] {
            guard let data = try? IconLoader.bytes(folder.appending(path: name), limit: 64 * 1024),
                  let entries = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
            return entries.compactMapValues(CharacterTraits.init)
        }
        return read("Characters.json").merging(read("Characters.private.json")) { _, extra in extra }
    }

    static func named(_ name: String) -> CharacterTraits? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return defaults[key] ?? defaults.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }
}
