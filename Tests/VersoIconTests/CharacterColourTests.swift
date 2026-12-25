import Foundation
import Testing
@testable import VersoUI

struct CharacterColourTests {
    @Test func onlyRecognisedFieldsSurvive() throws {
        try inFolder { folder in
            let url = folder.appending(path: "character.json")
            func read(_ json: String) throws -> CharacterTraits? {
                try Data(json.utf8).write(to: url)
                return CharacterTraits.read(in: folder)
            }
            let traits = try #require(try read(##"{"carry":"suit","farewell":"leaf","colours":{"ground":"#aB05B2","accent":"#12345Z"}}"##))
            #expect(traits.ground == 0xab05b2 && traits.accent == nil)
            #expect(CarryStyle(character: "Custom", traits: traits) == .powered)
            #expect(Farewell(character: "Spider", traits: traits) == .leaves)
            for bad in ["[]", "{", ##"{"colours":{"ground":"#-12345","accent":"123456"}}"##,
                        ##"{"farewell":[],"carry":"still","colours":{"ground":42}}"##,
                        #"{"carry":"suit"}"# + String(repeating: " ", count: 4096)] {
                #expect(try read(bad) == nil)
            }
            try FileManager.default.removeItem(at: url)
            let real = folder.appending(path: "elsewhere")
            try Data(#"{"carry":"suit"}"#.utf8).write(to: real)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: real)
            #expect(CharacterTraits.read(in: folder) == nil)
        }
    }
}
