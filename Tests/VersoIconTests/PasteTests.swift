import AppKit
import Carbon.HIToolbox
import Testing
@testable import VersoUI

@MainActor struct PasteTests {
    private let target = PasteTarget(pid: 424242, launched: .distantPast)

    @Test func waitsForTheKeysAndUsesTheCommandLayoutOnce() async {
        let target = self.target
        var held = 3, sends = 0
        let layout: (CGKeyCode) -> String = { $0 == 47 ? "V" : "x" }
        let sender = Paster(front: { target }, secure: { false }, permitted: { true }, modifiersHeld: { held > 0 },
                            wait: { held -= 1 }, key: { Paster.findV(layout) }, post: { pid, key in
            #expect(held == 0 && pid == target.pid && key == 47)
            sends += 1
            return true
        })
        #expect(await sender.paste(into: target, current: { true }) == .pasted)
        #expect(sends == 1)
        #expect(Paster.findV { _ in "x" } == nil)
        #expect(Paster.findV { $0 == 9 ? "v" : "" } == 9)
    }

    @Test func neverRetriesOrSendsAfterAnyGuardFails() async {
        let target = self.target
        var front = target, secure = false, allowed = true, held = true, current = true
        var sends = 0, prompts = 0, waits = 0
        var sender = Paster(front: { front }, secure: { secure }, permitted: { allowed }, modifiersHeld: { held },
                            wait: { waits += 1 }, key: { 9 }, post: { _, _ in sends += 1; return false }, request: { prompts += 1 })
        func attempt(_ app: PasteTarget?) async -> Paster.Outcome {
            await sender.paste(into: app) { current }
        }
        #expect(await attempt(nil) != .pasted)
        #expect(await attempt(.init(pid: getpid())) != .pasted)
        #expect(await attempt(target) != .pasted && waits == 65)
        allowed = false
        #expect(await attempt(target) == .permission)
        allowed = true
        secure = true
        #expect(await attempt(target) != .pasted)
        secure = false
        sender.wait = { held = false; front = PasteTarget(pid: 42) }
        #expect(await attempt(target) != .pasted)
        front = PasteTarget(pid: target.pid, launched: .now)
        #expect(await attempt(target) != .pasted)
        front = target
        held = true
        sender.wait = { held = false; secure = true }
        #expect(await attempt(target) != .pasted)
        secure = false
        held = true
        sender.wait = { held = false; current = false }
        #expect(await attempt(target) == .cancelled)
        current = true
        sender.key = { nil }
        #expect(await attempt(target) != .pasted)
        sender.key = { front = PasteTarget(pid: 111); return 9 }
        #expect(await attempt(target) != .pasted)
        #expect(sends == 0 && prompts == 0)
        front = target
        sender.key = { 9 }
        #expect(await attempt(target) != .pasted)
        #expect(sends == 1)
    }

    @Test func placementAndShiftedNumbers() {
        let area = CGRect(x: -1300, y: 100, width: 1230, height: 760)
        for mode in ClipPosition.allCases {
            for point in [CGPoint.zero, CGPoint(x: -1300, y: 860), CGPoint(x: -70, y: 100)] {
                let frame = mode.frame(pointer: point, in: area, last: .zero)
                #expect(area.contains(frame) && frame.size == CGSize(width: 360, height: 420))
            }
        }
        let last = CGPoint(x: -1100, y: 120)
        #expect(ClipPosition.last.frame(pointer: .zero, in: area, last: last).origin == last)
        #expect(ClipPosition.middle.frame(pointer: .zero, in: area, last: nil).midX == area.midX)
        #expect(ClipWindow.number(kVK_ANSI_9, "(") == 9)
        #expect(ClipWindow.number(kVK_ANSI_1, "&") == 1)
        #expect(ClipWindow.number(kVK_ANSI_0, "0") == nil)
        #expect(Shortcut.standard["clipboard"]?.carbonModifiers == UInt32(cmdKey | shiftKey))
    }
}

extension PasteTests {
    @Test func destinationIsCheckedAfterTheFinalModifierCheck() async {
        let target = self.target
        var front = target, checks = 0, posts = 0
        let paster = Paster(front: { front }, secure: { false }, permitted: { true }, modifiersHeld: {
            checks += 1
            if checks == 2 { front = PasteTarget(pid: 424241) }
            return false
        }, key: { 9 }, post: { _, _ in posts += 1; return true })
        #expect(await paster.paste(into: target, current: { true }) != .pasted)
        #expect(posts == 0)
    }

    @Test func secureInputIsCheckedAfterTheFinalModifierCheck() async {
        for (anywhere, expected) in [(false, 0), (true, 1)] {
            var secure = false, checks = 0, posts = 0
            let target = self.target
            let paster = Paster(front: { target }, secure: { secure }, permitted: { true }, modifiersHeld: {
                checks += 1
                if checks == 2 { secure = true }
                return false
            }, key: { 9 }, post: { _, _ in posts += 1; return true })
            _ = await paster.paste(into: target, anywhere: anywhere, current: { true })
            #expect(posts == expected)
        }
    }
}
