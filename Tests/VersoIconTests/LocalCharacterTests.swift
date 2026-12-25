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

    @Test func aSlowDrawingDoesNotHoldUpOtherPortraits() throws {
        try inFolder { root in
            try pack("Pip", in: root)
            let slow = root.appending(path: "Slow")
            try FileManager.default.createDirectory(at: slow, withIntermediateDirectories: true)
            // A valid sheet if drawn. Reusing the first circle twice at each level makes
            // drawing it expensive, but whether it is listed never depends on machine speed.
            let depth = 17
            var svg = ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 400 200"><defs><g id="a0"><circle cx="40" cy="50" r="24"/></g>"##
            for i in 1...depth { svg += "<g id=\"a\(i)\"><use xlink:href=\"#a\(i-1)\"/><use xlink:href=\"#a\(i-1)\" x=\"1\"/></g>" }
            svg += "</defs><use xlink:href=\"#a\(depth)\"/>"
            for i in 1..<7 { svg += "<circle cx=\"\(i % 4 * 100 + 50)\" cy=\"\(i / 4 * 100 + 50)\" r=\"24\"/>" }
            try Data((svg + "</svg>").utf8).write(to: slow.appending(path: "idle.svg"))
            #expect(LocalCharacter.inFolder(root).map(\.name) == ["Pip"])
        }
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
            #expect(robin.needsImport(over: nil))
            #expect(!robin.needsImport(over: Persona(name: "Robin")))
            #expect(!robin.needsImport(over: Persona(name: "Robin", file: "missing.png")))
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
            #expect(robin.needsImport(over: Persona(name: "Robin")))
            #expect(!robin.needsImport(over: Persona(name: "Robin", importedAt: robin.changed)))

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
