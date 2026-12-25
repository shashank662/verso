import Foundation
import Testing
@testable import VersoUI

struct LocalCharacterTests {
    private func pack(_ name: String, in root: URL) throws {
        let folder = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png(draw(400, 200, background: rgb(0x00ff00)) { pen in
            for i in 0..<7 {
                pen.disc(rgb(0x5544bb), Double(i % 4 * 100 + 50), Double(i / 4 * 100 + 50), 32)
            }
        }).write(to: folder.appending(path: "idle.png"))
    }

    @Test func notesBesideSheetsAreIgnored() throws {
        try inFolder { root in
            try pack("Pip", in: root)
            let pip = root.appending(path: "Pip")
            try Data("{}".utf8).write(to: pip.appending(path: "idle.json"))
            #expect(Controller.sheetSets(in: pip).first?.sheets[.idle]?.lastPathComponent == "idle.png")
            #expect(LocalCharacter.inFolder(root).map(\.name) == ["Pip"])
            try Data("note".utf8).write(to: root.appending(path: "page.html"))
            #expect(Controller.sheetSets(in: root).map(\.name) == ["Pip"])
        }
    }

    @Test func bundledCharactersAreDefaultsAndKeepTheirPortraits() throws {
        try inFolder { root in
            let mine = root.appending(path: "Mine"), bundled = root.appending(path: "Bundled")
            try pack("Robin", in: bundled)
            try pack("Spider", in: bundled)
            let first = LocalCharacter.inFolder(mine, bundled: bundled)
            #expect(first.map(\.name) == ["Robin"])
            let robin = try #require(first.first)
            #expect(robin.changed == nil)
            #expect(robin.needsImport(over: nil, in: mine))
            #expect(!robin.needsImport(over: Persona(name: "Robin"), in: mine))
            #expect(!robin.needsImport(over: Persona(name: "Robin", file: "missing.png"), in: mine))
            let next = LocalCharacter.inFolder(mine, bundled: bundled, known: first)
            #expect(next.first?.portrait === robin.portrait)
            #expect(!FileManager.default.fileExists(atPath: mine.path))
        }
    }

    @Test func onlyUsablePersonalFoldersOverrideTheMatchingDefault() throws {
        try inFolder { root in
            let mine = root.appending(path: "Mine"), bundled = root.appending(path: "Bundled")
            try pack("Robin", in: bundled)
            try pack("Finch", in: bundled)
            try pack("robin", in: mine)
            try pack("Wren", in: mine)
            let personal = LocalCharacter.inFolder(mine)
            #expect(personal.map(\.name) == ["robin", "Wren"])
            let merged = LocalCharacter.inFolder(mine, bundled: bundled, known: personal)
            #expect(merged.map(\.name) == ["Finch", "robin", "Wren"])
            let robin = try #require(merged.first { $0.name == "robin" })
            #expect(robin.changed != nil)
            #expect(robin.portrait === personal.first?.portrait)
            #expect(robin.needsImport(over: Persona(name: "Robin"), in: mine))
            #expect(!robin.needsImport(over: Persona(name: "Robin", importedAt: robin.changed), in: mine))

            let idle = mine.appending(path: "robin/idle.png")
            try Data("broken".utf8).write(to: idle)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(30)], ofItemAtPath: idle.path)
            let fallback = LocalCharacter.inFolder(mine, bundled: bundled, known: merged)
            #expect(fallback.map(\.name) == ["Finch", "Robin", "Wren"])
            let restored = try #require(fallback.first { $0.name == "Robin" })
            #expect(restored.changed == nil)
            #expect(restored.portrait !== robin.portrait)
        }
    }
}
