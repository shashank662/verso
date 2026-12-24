import AppKit
import Testing
@testable import VersoUI

@Suite("Characters that come with Verso") @MainActor
struct CastTests {
    /// Every occasion has a script that can be followed.
    @Test func theScriptsMakeSense() {
        for pose in Pose.allCases {
            let steps = Cast.steps(for: pose)
            #expect(steps.count == (pose == .idle ? 1 : 7), "\(pose)")
            for step in steps {
                #expect(Cast.place(of: step.pose) != nil, "\(pose): \(step.pose)")
                if let thing = step.thing { #expect(NSImage(systemSymbolName: thing, accessibilityDescription: nil) != nil, "\(pose): macOS has no \(thing)") }
            }
        }
        #expect(Cast.things(for: Pose.allCases).count == Set(Pose.allCases.flatMap(Cast.steps).compactMap(\.thing)).count)
    }

    @Test func symbolsCanBeMirrored() {
        let oneWay: Set<String> = ["checkmark.seal.fill", "checkmark.circle.fill", "zzz", "chart.line.uptrend.xyaxis"]
        for pose in Pose.allCases where pose != .price {
            #expect(oneWay.isDisjoint(with: Cast.steps(for: pose).compactMap(\.thing)), "\(pose)")
        }
    }

    /// Two pictures in a row that are the same would become one when they are saved, and the moves would not fit any more.
    @Test(arguments: Cast.allCases) func everybodyCanDoEverything(_ cast: Cast) throws {
        let sheet = try #require(cast.sheet), things = Cast.things(for: Pose.allCases)
        #expect(sheet.width == 9 * Int(Cast.cell.width) && sheet.height == 5 * Int(Cast.cell.height))
        for pose in Pose.allCases {
            let frames = try #require(Cast.frames(for: pose, from: sheet, things), "\(pose)"), bytes = frames.compactMap { SpriteSheet.Pixels($0)?.bytes }
            #expect(bytes.count == (pose == .idle ? 1 : 7) && Set(frames.map(\.width)).count == 1 && Set(frames.map(\.height)).count == 1)
            #expect(zip(bytes, bytes.dropFirst()).allSatisfy { $0 != $1 }, "\(cast.name), \(pose): two are the same")
        }
        #expect(cast.portrait() != nil && Cast.named(cast.name.uppercased()) == cast)
    }

    /// Nothing keeps anybody from working for longer than this.
    @Test func everythingIsOverSoon() {
        for pose in Pose.allCases { if let rounds = pose.rounds {
            let length = (pose.beats.isEmpty ? 6 * 0.14 + 0.45 : pose.beats.reduce(0, +)) * Double(rounds)
            #expect(length <= Pose.longest, "\(pose) takes \(length) s")
        } }
        #expect(Pose.longest <= 4 && Scenery.length <= 4)
    }
}
