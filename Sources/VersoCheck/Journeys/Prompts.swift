import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// From a wish in somebody's own words to a prompt that says everything.
    static func prompts() async throws {
        let line = PretendLine(), controller = try await makeController(demo: false, line: line)
        controller.prefs.usesBubble = true
        controller.prefs.panelSize = Preferences.smallestPanel
        controller.start()
        controller.showPanel(.ask); await pause(400)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel), model = controller.model, desk = model.ask, made = desk.prompts, store = controller.store, board = model.notebook.board, look = ProcessInfo.processInfo.environment["VERSO_LOOK"]
        func shoot(_ name: String, _ window: NSWindow? = nil) { if let look { Shell2.shoot(window ?? panel, look + "/prompt-\(name).png") } }
        let wand = "Make a prompt", wish = "bro make the login page faster, dont touch the api"
        expect(!model.makePrompt("  \n") && line.calls.isEmpty, "without a word there is nothing to make one from")

        await hands.type(wish)
        shoot("typed")
        expect(panel.allowsToolTipsWhenApplicationIsInactive, "tooltips come while another app is active, as it nearly always is")
        await hands.click(wand, role: kAXButtonRole as String)
        await eventually("the assistant is asked") { line.calls.count == 1 }
        expect(line.calls[0].question == .prompt(for: wish, by: .claude) && line.calls[0].question.text.contains(wish), "for a prompt, with the words that were typed")
        expect(store.chats.isEmpty && desk.drafts[0] == wish, "it is no chat, and the words stay in the field")
        func magic(_ view: NSView? = panel.contentView) -> [MagicStage] { (view as? MagicStage).map { [$0] } ?? (view?.subviews ?? []).flatMap(magic) }
        func moves(_ layer: CALayer) -> Int { (layer.animationKeys() ?? []).count + (layer.sublayers ?? []).map(moves).reduce(0, +) }
        let icon = controller.iconWindow.icon
        await eventually("stars around the figure while it is written") { icon.magic.map(moves) == 18 }
        await eventually("a little magic while there is nothing to read") { magic().count == 2 && magic().allSatisfy { moves($0.root) > 5 } }
        expect(hands.find("Claude is writing your prompt") != nil && hands.find(wand, role: kAXButtonRole as String) == nil, "and the wand says what is going on")
        expect(magic().allSatisfy { stage in (stage.root.sublayers ?? []).allSatisfy { $0.contentsScale == panel.backingScaleFactor } }, "drawn as finely as the screen allows")
        shoot("magic")
        let before = magic().map { ObjectIdentifier($0.root) }
        line.calls[0].say("Make the login page")
        await eventually("it can be read while it is written") { hands.find("Make the login page") != nil }
        expect(magic().count == 1 && magic().allSatisfy { before.contains(ObjectIdentifier($0.root)) }, "the words take the place of the lines, and the wand goes on without a jolt")
        shoot("writing")
        line.calls[0].heard(.text("```\nMake the login page of our app load faster.\n\n- Leave the API as it is.\n- Measure before and after.\n```"))
        line.calls[0].end()
        let prompt = "Make the login page of our app load faster.\n\n- Leave the API as it is.\n- Measure before and after."
        await eventually("and then it is there, without a fence around it") { made.text == prompt && !made.isWriting }
        await pause(200)
        expect(magic().isEmpty && icon.magic == nil, "then nothing moves any more")
        shoot("ready")
        expect(controller.notes.isEmpty, "nobody is told about what they are looking at")
        for name in ["Copy", "Ask Claude", "Again", "Remove the prompt"] { expect(hands.find(name, role: kAXButtonRole as String).map { panel.frame.contains($0.frame) } == true, "“\(name)” fits into the smallest window") }
        await hands.click("Copy", role: kAXButtonRole as String)
        await eventually("Copy copies it") { board.string(forType: .string) == prompt }

        // Changed by hand, and another one
        await hands.click("Prompt", role: kAXTextFieldRole as String)
        await eventually("(the cursor is in it)") { (panel.firstResponder as? NSTextView)?.string == prompt }
        await hands.type(" Tell me what was slow.")
        await eventually("it can be put right by hand") { made.text.contains("Tell me what was slow.") }
        let own = made.text
        await hands.click("Again", role: kAXButtonRole as String)
        await eventually("another one from the same words") { line.calls.count == 2 && line.calls[1].question == line.calls[0].question }
        line.calls[1].end(.failed("Claude isn’t signed in."))
        await eventually("when that fails, it says why") { made.problem == "Claude isn’t signed in." && made.text == own }
        await hands.click("Again", role: kAXButtonRole as String)
        await eventually("(once more)") { line.calls.count == 3 }
        line.calls[2].say("Another prompt."); line.calls[2].end()
        await eventually("a new one takes its place") { made.text == "Another prompt." && made.problem == nil }
        model.undo()
        expect(made.text == own, "and Undo brings back what somebody has worked on")

        // Stopping
        await hands.click("Again", role: kAXButtonRole as String)
        await eventually("(on its way)") { line.calls.count == 4 && made.isWriting }
        expect(magic().count == 2, "(with the magic again)")
        await hands.click("Stop", role: kAXButtonRole as String)
        await eventually("it can be stopped") { line.calls[3].wasStopped && !made.isWriting && made.text == own }
        await eventually("which ends the magic") { magic().isEmpty && icon.magic == nil }
        Motion.reducedForTests = true
        await hands.click("Again", role: kAXButtonRole as String)
        await eventually("with Reduce Motion on, it is there and stands still") { magic().count == 2 && magic().allSatisfy { moves($0.root) == 0 } && icon.magic.map(moves) == 0 }
        for size in [Preferences.sizes.lowerBound, 76, Preferences.sizes.upperBound] {
            controller.prefs.iconSize = size
            await eventually("the stars fit around a figure of \(Int(size)) points") {
                guard let magic = icon.magic, icon.size == size, let whole = icon.layer else { return false }
                return (magic.sublayers ?? []).count == 6 && (magic.sublayers ?? []).allSatisfy { star in
                    guard let path = (star as? CAShapeLayer)?.path else { return false }
                    return whole.bounds.contains(star.convert(path.boundingBox.insetBy(dx: -1, dy: -1), to: whole))
                }
            }
            shoot("stars-\(Int(size))", controller.iconWindow)
        }
        controller.prefs.iconSize = 76
        await hands.click("Stop", role: kAXButtonRole as String); await eventually("(stopped)") { !made.isWriting }
        Motion.reducedForTests = nil
        line.calls[3].heard(.text("too late")); line.calls[3].heard(.done); await pause(150)
        expect(made.text == own, "and what comes after that changes nothing")

        // Asking with it
        await hands.click("Ask Claude", role: kAXButtonRole as String)
        await eventually("it is asked in place of what was typed") { line.calls.count == 6 && line.calls[5].question.text == own && !line.calls[5].question.isForPrompt }
        expect(store.chats.count == 1 && desk.open == store.chats[0].id && !made.isShown && desk.drafts.isEmpty, "as a chat, and nothing is left over")
        line.calls[5].say("Done."); line.calls[5].end(); await pause(150)
        desk.show(nil); model.focusRequest += 1; await pause(400)

        // T3 Code gets prompts, and never writes any
        desk.current = .t3code; desk.folder = "/Users/anna/shop"
        await hands.type("add a dark mode")
        await hands.key("\r", code: 36, .command)
        await eventually("⌘Return does it as well") { line.calls.count == 7 }
        guard line.calls.count == 7 else { return finish(controller) }
        expect(line.calls[6].question.assistant == .claude && desk.current == .t3code, "somebody else writes it: a thread would set to work")
        line.calls[6].say("Add a dark mode."); line.calls[6].end()
        await eventually("(ready)") { made.text == "Add a dark mode." }
        expect(hands.find("Ask T3 Code", role: kAXButtonRole as String) != nil, "but it can be asked with it")
        await hands.click("Remove the prompt", role: kAXButtonRole as String)
        await eventually("it can be taken away") { !made.isShown }
        model.undo()
        expect(made.text == "Add a dark mode.", "and brought back")
        model.dropPrompt(); desk.drafts = [:]; desk.current = .claude

        // From any app
        controller.closePanel(); await pause(300)
        controller.showCapture(.ask); await pause(500)
        guard let small = controller.capture else { return expect(false, "the small window opens") }
        let fingers = Hands(window: small)
        await fingers.type("write to my landlord, the tap leaks")
        await eventually("the small window offers it") { fingers.find("Make a prompt", role: kAXButtonRole as String) != nil }
        shoot("small", small)
        await fingers.click("Make a prompt", role: kAXButtonRole as String)
        expect(icon.isMagic, "the figure takes over the magic")
        await eventually("and goes") { line.calls.count == 8 && !small.isOpen && model.captureDraft.isEmpty }
        model.saveDrafts()
        expect(store.setting("drafts")?.contains("the tap leaks") == true, "the words are kept, should Verso end before it is there")
        line.calls[7].say("Write a short message to my landlord."); line.calls[7].end()
        await eventually("and stops when it is there") { icon.magic == nil }
        await eventually("he says when it is ready") { controller.notes.first?.title == "Your prompt is ready" && controller.notes.first?.choices.map(\.title) == ["Copy", "Show"] }
        controller.notes.first?.choices[0].action()
        await eventually("Copy is one click") { board.string(forType: .string) == "Write a short message to my landlord." }
        controller.notes.first?.choices[1].action(); await pause(400)
        expect(panel.isOpen && model.tab == .ask && desk.open == nil && hands.find("From: write to my landlord, the tap leaks") != nil, "and Show leads to it, with the words it was made from")
        shoot("from")

        // It doesn't come while nobody looks
        controller.notes.forEach(controller.dismiss)
        model.dropPrompt(); controller.closePanel(); await pause(300)
        model.makePrompt("something"); await eventually("(asked)") { line.calls.count == 9 }
        line.calls[8].end(.failed("No network."))
        await eventually("a failure is told too") { controller.notes.first?.title == "No prompt this time" && controller.notes.first?.text == "No network." }
        model.makePrompt("something else"); await eventually("(asked)") { line.calls.count == 10 }
        made.stop()
        expect(made.isShown && made.problem == AskDesk.stopped && made.request == "something else", "stopped, the words can still be found")

        // A restart in the middle, and one after it was ready
        model.makePrompt("plan the trip"); await eventually("(asked)") { line.calls.count == 11 }
        model.saveDrafts()
        func again() async throws -> Controller { let other = try await makeController(demo: false, at: controller.store.home, line: PretendLine()); return other }
        var next = try await again()
        expect(next.model.ask.prompts.request == "plan the trip" && next.model.ask.prompts.problem != nil && !next.model.ask.prompts.isWriting, "after a restart the words are there, and nothing is asked by itself")
        line.calls[10].say("Plan a trip."); line.calls[10].end()
        await eventually("(ready)") { made.text == "Plan a trip." }
        model.saveDrafts()
        next = try await again()
        expect(next.model.ask.prompts.text == "Plan a trip." && next.model.ask.prompts.problem == nil, "a finished one as well")
        model.dropPrompt(); model.saveDrafts()
        expect(store.setting("drafts") == nil, "and what was taken away is gone")
        finish(controller)

        try await models()

        // Only T3 Code is there
        let alone = try await makeController(demo: false, line: PretendLine([.t3code]))
        alone.start(); alone.showPanel(.ask); await pause(400)
        if let panel = alone.panel { expect(Hands(window: panel).find(wand) == nil && !alone.model.makePrompt("x"), "with T3 Code alone nobody can write one, so it isn’t offered") }
        finish(alone)
    }

    /// Claude is always told which model, so that nobody pays for one they never chose.
    private static func models() async throws {
        let line = PretendLine(), controller = try await makeController(demo: false, line: line), model = controller.model, desk = model.ask
        controller.start(); controller.showPanel(.ask); await pause(400)
        guard let panel = controller.panel else { return expect(false, "the panel opens") }
        let hands = Hands(window: panel)
        desk.begin("One", shows: true); await eventually("(asked)") { line.calls.count == 1 }
        expect(line.calls[0].question.model == .opus, "Opus answers, unless somebody chooses another one")
        line.calls[0].heard(.began(session: "s-1")); line.calls[0].say("Yes."); line.calls[0].end(); await pause(150)
        model.showsSettings = true
        guard let picker = await hands.waitFor("Claude model", role: kAXPopUpButtonRole as String) else { return expect(false, "there is a choice in Settings") }
        hands.scroll(to: picker.frame); await pause(250)
        if let look = ProcessInfo.processInfo.environment["VERSO_LOOK"] { Shell2.shoot(panel, look + "/prompt-model.png") }
        controller.prefs.claudeModel = .sonnet; await pause(100)
        model.showsSettings = false
        desk.reply("Two"); await eventually("(asked)") { line.calls.count == 2 }
        expect(line.calls[1].question.model == .sonnet && line.calls[1].question.session == "s-1", "a chat goes on with the one that is chosen now")
        line.calls[1].end(.failed("No network.")); await pause(150)
        if let answer = desk.messages.last { desk.retry(answer) }
        await eventually("so does another try") { line.calls.count == 3 && line.calls[2].question.model == .sonnet }
        line.calls[2].end(.failed("No network.")); await pause(100)
        model.makePrompt("Three"); await eventually("and a prompt") { line.calls.count == 4 && line.calls[3].question.isForPrompt && line.calls[3].question.model == .sonnet }
        desk.prompts.stop()
        expect(Preferences(store: controller.store).claudeModel == .sonnet, "it is remembered")
        controller.store.set("ask.claude", "something new")
        expect(Preferences(store: controller.store).claudeModel == .opus, "and a name nobody knows is no harm")
        finish(controller)
    }
}
