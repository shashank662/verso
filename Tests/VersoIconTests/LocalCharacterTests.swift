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
            #expect(Wardrobe.sheetSets(in: pip).first?.sheets[.idle]?.lastPathComponent == "idle.png")
            #expect(LocalCharacter.inFolder(root).map(\.name) == ["Pip"])
            try Data("note".utf8).write(to: root.appending(path: "page.html"))
            #expect(Wardrobe.sheetSets(in: root).map(\.name) == ["Pip"])
        }
    }

    @Test func anUnavailableCharactersFolderKeepsPinnedColours() throws {
        try inFolder { root in
            let folder = root.appending(path: "Characters")
            let disk = root.appending(path: "Disk")
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: disk)
            let pin = CharacterTheme(name: "Robin", colours: .quiet)
            #expect(LocalCharacter.refresh(pin, from: [], in: folder) == pin)

            try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
            #expect(LocalCharacter.refresh(pin, from: [], in: folder) == nil)
        }
    }
}
