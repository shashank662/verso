import AppKit
import Synchronization
@testable import VersoCore
@testable import VersoUI

/// Stands in for Pushover and remembers what it was given. It leads nowhere.
final class PretendPhone: PhoneLine, Sendable {
    private struct State { var got: [(message: PhoneMessage, access: PhoneAccess, at: Date)] = [], answers: [PhoneOutcome] = [], isHeldUp = false, only: String? }
    private let state = Mutex(State())

    var got: [PhoneMessage] { state.withLock { $0.got.map(\.message) } }
    var accesses: [PhoneAccess] { state.withLock { $0.got.map(\.access) } }
    var times: [Date] { state.withLock { $0.got.map(\.at) } }
    /// What it says to the next ones. After that everything is delivered.
    func answer(_ outcomes: PhoneOutcome...) { state.withLock { $0.answers = outcomes } }
    /// Nobody hears back until this is false again, or only that one doesn't.
    func holdUp(_ isHeldUp: Bool, only title: String? = nil) { state.withLock { ($0.isHeldUp, $0.only) = (isHeldUp, title) } }

    func send(_ message: PhoneMessage, with access: PhoneAccess) async -> PhoneOutcome {
        let answer = state.withLock { state -> PhoneOutcome in
            state.got.append((message, access, .now))
            return state.answers.isEmpty ? .delivered : state.answers.removeFirst()
        }
        while state.withLock({ $0.isHeldUp && ($0.only ?? message.title) == message.title }) { try? await Task.sleep(for: .milliseconds(5)) }
        return answer
    }
}

/// A Keychain that can say no, and that notices when the codes for the iPhone are asked for on the main thread. A slow one would
/// hold up everything there.
final class PhoneSecrets: Secrets, Sendable {
    func entry(for watch: Int) -> SecretEntry?? { fussy.entry(for: watch) }
    let fussy = FussySecrets()
    private let seen = Mutex((any: false, onMain: false))
    var wasAsked: Bool { seen.withLock { $0.any } }
    var heldUpMain: Bool { seen.withLock { $0.onMain } }
    private func note(_ watch: Int) { if watch == 0 { seen.withLock { $0 = (true, $0.onMain || Thread.isMainThread) } } }
    private let gate = Mutex<DispatchSemaphore?>(nil)
    private let waiting = Mutex(false)
    var isReading: Bool { waiting.withLock { $0 } }
    func hold() { gate.withLock { $0 = DispatchSemaphore(value: 0) } }
    func release() { gate.withLock { $0?.signal(); $0 = nil } }
    func headers(for watch: Int, at address: String) -> [String: String]? {
        note(watch)
        if watch == 0, let gate = gate.withLock({ $0 }) {
            waiting.withLock { $0 = true }
            _ = gate.wait(timeout: .now() + 5)
            waiting.withLock { $0 = false }
        }
        return fussy.headers(for: watch, at: address)
    }
    func replace(_ old: [String: String], with headers: [String: String], for watch: Int, at address: String) -> Bool {
        note(watch); return fussy.replace(old, with: headers, for: watch, at: address)
    }
    func set(_ headers: [String: String], for watch: Int, at address: String) -> Bool { note(watch); return fussy.set(headers, for: watch, at: address) }
}

/// Whoever is, or isn't, at the Mac.
@MainActor private final class Somebody { var isHere = true, idle: () -> Double = { 0 } }

/// Alerts and reminders on their way to the iPhone, as far as the stand-in.
extension Drive {
    /// Nobody's codes, from Pushover's own documentation.
    static let codes = (user: "uQiRzpo4DXghDmr9QzzfQu27cmVRsG", token: "azGDORePK8gMaC0QOYAMyEEuzJnyUi")

    static func phone() async throws {
        // One of them alone, or several side by side, when it has to be quick.
        let only = ProcessInfo.processInfo.environment["VERSO_PART"]
        for (name, part) in [("connecting", connecting), ("leaving", leavingTheMac), ("between", between), ("macos", withNotifications), ("always", always), ("others", others), ("troubles", troubles), ("restarts", restarts), ("lid", lid)] as [(String, () async throws -> Void)] where only == nil || only == name { try await part() }
    }

    /// Connected, and everything is said by Verso itself.
    private static func open(_ line: PretendPhone, _ who: Somebody, secrets: any Secrets = PhoneSecrets(), at home: Home? = nil) async throws -> Controller {
        let controller = try await makeController(demo: false, at: home, secrets: secrets, pushover: line), phone = controller.phone
        (controller.prefs.usesBubble, controller.prefs.wrapsUp, controller.prefs.celebrates) = (true, false, false)
        controller.isHere = { who.isHere }
        controller.idleTime = { who.idle() }
        controller.start()
        await pause(100)
        if !phone.isOn {
            (phone.user, phone.token) = codes
            phone.connect()
            await eventually("(it is connected)") { phone.isOn && !phone.isBusy }
        }
        return controller
    }

    /// As if it had crashed: nothing is told that the end is near.
    private static func crash(_ controller: Controller) {
        controller.phone.isHere = { true }; controller.phone.idleTime = { 0 }; controller.phone.isOpen = { _ in true }
        controller.model.calendars.stop(); controller.engine.stop(); controller.bubble?.orderOut(nil); controller.iconWindow.orderOut(nil)
    }

    private static func noticed(_ controller: Controller, _ title: String, _ body: String = "", link: String? = nil, level: Alert.Level = .info) throws -> Alert {
        let store = controller.store, id = store.watches.first?.id ?? store.addWatch(name: "Exports", source: .hook(key: "exports"), rule: .everything) ?? 0
        guard let alert = store.record(id, state: WatchState(), draft: AlertDraft(title: title, body: body, details: body.isEmpty ? [] : [Detail("Rows", "4,711")], link: link, level: level)) else { throw CheckProblem("No alert") }
        return alert
    }

    /// Something that came due a minute ago.
    @discardableResult private static func ring(_ controller: Controller, _ title: String, notes: String = "") -> Reminder? {
        let due = Date.now.addingTimeInterval(-60), id = controller.store.addReminder(title: title, due: Due(due, hasTime: true, calendar: controller.store.calendar), notes: notes)
        controller.lookAtClock(now: due.addingTimeInterval(-60)); controller.lookAtClock()
        return controller.store.reminders.first { $0.id == id }
    }

    /// The next look, compared with what it should be in seconds.
    private static func looks(_ phone: PhoneDesk, in seconds: Double) -> Bool { phone.nextLook.map { abs($0.timeIntervalSinceNow - seconds) < 1.5 } ?? false }
    private static func settled() async { await pause(60) }
    /// Whatever could go by now has gone.
    private static func quiet(_ phone: PhoneDesk) async { repeat { await settled() } while phone.isSending }

    // MARK: Setting it up

    private static func connecting() async throws {
        let line = PretendPhone(), secrets = PhoneSecrets(), controller = try await makeController(demo: false, secrets: secrets, pushover: line, line: PretendLine()), phone = controller.phone, model = controller.model, store = controller.store
        // A clipboard, though not the real one
        let board = NSPasteboard(name: NSPasteboard.Name("verso-check-\(UUID().uuidString)")), confidential = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        var copied: String? { board.string(forType: .string) }
        var opened: [String] = [], planes = 0
        controller.prefs.usesBubble = true
        controller.start()
        expect(phone.board == nil, "a test never gets near the real clipboard")
        (phone.board, phone.browse, phone.sent) = (board, { opened.append($0.absoluteString) }, { planes += 1 })
        await pause(150)

        controller.announce([try noticed(controller, "Nobody hears this")])
        ring(controller, "Nor this")
        phone.look(isGone: true)
        await settled()
        expect(line.got.isEmpty && phone.nextLook == nil && !secrets.wasAsked && store.setting("phone.memory") == nil, "as long as it is not connected, nothing happens at all")
        controller.notes.forEach(controller.dismiss)

        /// The way back into Settings, after the panel was closed for long enough to be let go.
        func settings() async -> Hands {
            controller.closePanel(); controller.releasePanel()
            controller.showPanel(settings: true)
            await eventually("Settings reaches its size") { controller.panel?.isTravelling == false }
            return Hands(window: controller.panel ?? NSWindow())
        }
        /// How much is in the field that has the keyboard. nil when none has.
        func field(_ hands: Hands) -> Int? { (hands.window.firstResponder as? NSTextView)?.string.count }
        func isInSight(_ hands: Hands, _ text: String) -> Bool { hands.find(text).map { hands.window.frame.contains($0.frame) } ?? false }
        controller.prefs.panelSize = Preferences.smallestPanel
        var hands = await settings()
        expect(!isInSight(hands, "Encryption key") && field(hands) == nil, "(Settings starts at the top)")
        func checkData(_ withPhone: Bool) async {
            for asks in [false, true] {
                controller.model.setFeature(.ask, on: asks)
                await pause(120)
                expect(await hands.sees("Your data"), "there is a note about data")
                let note = hands.things().map { $0.label + $0.value }.first { $0.contains("daily database backups") } ?? ""
                expect(!note.isEmpty && note.contains("encrypted") == withPhone && note.contains("your chosen assistant") == asks
                       && note.contains("Nothing is uploaded") == (!asks && !withPhone), "what leaves this Mac follows both switches", note)
            }
        }
        await checkData(false)
        expect(field(hands) == nil, "no field takes the keyboard just because somebody scrolls past it")
        for (name, address) in [("Open pushover.net/clients/ios", "https://pushover.net/clients/ios"), ("Open pushover.net/apps/build", "https://pushover.net/apps/build")] {
            await hands.click(name, role: "AXButton")
            await eventually("each step leads to the right page") { opened.last == address }
        }
        await hands.click("User key", role: "AXTextField")
        func hasAccent() -> Bool {
            guard let editor = hands.window.firstResponder as? NSTextView else { return false }
            return Theme.rgb(editor.insertionPointColor) == Theme.rgb(NSColor(model.accent.color))
        }
        expect(hasAccent(), "the user key has the theme’s insertion point")
        await hands.type(String(codes.user.dropLast()))
        expect(hands.find("Step 2") != nil && !phone.canConnect, "half a code is not taken for a whole one")
        await hands.type(String(codes.user.suffix(1)))
        await eventually("a code that can be right gets its check mark") { hands.find("User key, done") != nil && hands.find("Step 3") != nil }
        expect(!hands.things().contains { ($0.label + $0.value).contains(codes.user) }, "and is never shown")

        // The browser comes to the front, and the panel goes.
        hands = await settings()
        expect(phone.user == codes.user && isInSight(hands, "User key, done") && isInSight(hands, "Step 3"), "whoever comes back with the next code finds everything as it was, and in sight")
        expect(field(hands) == 0, "with the keyboard in the field that is still empty", "\(field(hands) ?? -1)")
        expect(hasAccent(), "the token has the theme’s insertion point")
        await hands.type(codes.token)
        expect(phone.token == codes.token && phone.user == codes.user, "so it can be pasted right away")
        await hands.click("Copy the encryption key", role: "AXButton")
        await eventually("the key can be copied") { copied == phone.key && phone.hasCopied && hands.find("Encryption key, done") != nil }
        expect(phone.keyLeaves.map { abs($0.timeIntervalSinceNow - 180) < 2 } == true && model.toast?.text == "Copied for 3 minutes", "for a few minutes, and it says so", model.toast?.text ?? "")
        let key = phone.key
        expect(key.count == 64 && key.allSatisfy(\.isHexDigit), "it is one that Verso has made")
        expect(isInSight(hands, "Connect and send a test") && isInSight(hands, "Nothing can be sent while this Mac sleeps."), "all of it fits into the smallest window")
        expect(hands.find("Search settings", role: "AXTextField") == nil, "which takes the search field out of the way")
        await hands.key("f", code: 3, .command)
        await hands.type("sound")
        await eventually("until somebody asks for it") { model.settingsText == "sound" && hands.find("Search settings", role: "AXTextField") != nil && hands.find("Sound", role: "AXCheckBox") != nil }
        await hands.escape()

        model.showsSettings = false
        expect(model.toast == nil, "the copy message stays on its page")
        phone.isLookedFor = true
        hands = await settings()
        await pause(350)
        expect(isInSight(hands, "API token, done") && field(hands) == nil, "with both of them there, no field takes the keyboard")
        phone.isLookedFor = true
        controller.closePanel(); controller.releasePanel()
        controller.showPanel(settings: true)
        if let panel = controller.panel {
            panel.motion.finish()
            await pause(60)
            hands = Hands(window: panel)
            if let token = await hands.waitFor("API token", role: "AXTextField") {
                await hands.click(token.frame)
                await pause(350)
                expect(field(hands) == codes.token.count && hasAccent(), "an early click keeps the keyboard")
            } else { expect(false, "the token can be edited") }
        }

        // A quick return keeps the same window, including its previous field editor.
        await hands.click("API token", role: "AXTextField")
        expect(field(hands) == codes.token.count, "a deliberate click still edits a completed code")
        phone.isLookedFor = true
        controller.closePanel()
        controller.showPanel(settings: true)
        await eventually("the same Settings panel reopens") { controller.panel === hands.window && controller.panel?.isTravelling == false }
        await hands.type("x")
        expect(field(hands) == nil && phone.user == codes.user && phone.token == codes.token, "typing on return cannot change either completed code")
        if phone.user != codes.user || phone.token != codes.token { (phone.user, phone.token) = codes }

        // What may go wrong
        func connect(_ outcome: PhoneOutcome) async {
            line.answer(outcome)
            let count = line.got.count
            await hands.click("Connect and send a test", role: "AXButton")
            await eventually("(it was tried)") { line.got.count == count + 1 && !phone.isBusy }
            await pause(100)
        }
        phone.copyKey()
        expect(model.toast != nil, "copying again says so")
        await connect(.refused("Pushover says: application token is invalid."))
        expect(model.toast == nil, "the error is clear of the copy message")
        expect(!phone.isOn && !secrets.wasAsked && isInSight(hands, "Pushover says: application token is invalid."), "what Pushover doesn’t take is not kept, and the reason is in sight", phone.problem ?? "no reason")
        expect(phone.user == codes.user && phone.token == codes.token && phone.key == key, "and nothing has to be typed again")
        await connect(.failed("This Mac is offline.", mayHaveArrived: false))
        expect(!phone.isOn && !secrets.wasAsked && phone.problem?.hasPrefix("This Mac is offline.") == true, "nor when it could not be tried")
        secrets.fussy.refuses = true
        await connect(.delivered)
        expect(!phone.isOn && phone.problem?.contains("your Keychain didn’t take the codes") == true && phone.token == codes.token, "without the Keychain it is not connected either, and says so", phone.problem ?? "no reason")
        secrets.fussy.refuses = false
        expect(planes == 0, "(nothing to be glad about yet)")
        await connect(.delivered)
        let access = PhoneAccess(user: codes.user, token: codes.token, key: key)
        expect(phone.isOn && phone.problem == nil && access.map { secrets.fussy.phone == .ready($0) } == true, "then it is connected, with the codes in the Keychain")
        expect(line.accesses.allSatisfy { $0 == access } && line.got.allSatisfy { $0.title == "Verso can reach you here" } && planes == 1, "after a test that arrived")
        expect(phone.user.isEmpty && phone.token.isEmpty && phone.key != key, "and nowhere else any more")
        await checkData(true)
        let written = try [store.home.database.path, store.home.database.path + "-wal"].map { try String(decoding: Data(contentsOf: URL(filePath: $0)), as: UTF8.self) }.joined()
        expect(![codes.user, codes.token, key].contains(where: written.contains), "none of the codes is in the database")

        // Connected
        phone.isLookedFor = true
        hands = await settings()
        expect(["When to send", "Send a test", "Copy the key", "Disconnect", "Nothing can be sent while this Mac sleeps."].allSatisfy { isInSight(hands, $0) }, "after that there is only little left")
        expect(isInSight(hands, "Sent. If your iPhone can’t show what it says, paste the key"), "and what to do if the iPhone can’t read it")
        await hands.click("Copy the key", role: "AXButton")
        await eventually("the key in use can be copied again") { copied == key }
        await hands.click("Send a test", role: "AXButton")
        await eventually("a test can be sent any time") { line.got.count == 5 && planes == 2 && phone.testedAt != nil }
        line.answer(.failed("The connection dropped.", mayHaveArrived: true))
        await hands.click("Send a test", role: "AXButton")
        await eventually("and says what is wrong") { isInSight(hands, "The connection dropped.") && phone.testedAt == nil && planes == 2 }
        await hands.click("Always send to iPhone", role: "AXButton")
        await eventually("when to send can be chosen") { phone.isAlways && store.setting("phone.always") == "1" }
        await hands.click("When I’m away", role: "AXButton")
        await eventually("and changed back") { !phone.isAlways }

        // Leaving again
        secrets.fussy.isLocked = true
        await hands.click("Disconnect", role: "AXButton")
        await eventually("codes that could not be removed are not called gone") { phone.isOn && phone.problem?.contains("didn’t let go of the codes") == true }
        phone.copyKey()
        await eventually("nor is a key copied that can’t be read") { model.toast?.text.contains("can’t be read right now") == true && copied == key }
        secrets.fussy.isLocked = false
        await hands.click("Disconnect", role: "AXButton")
        await eventually("disconnected, the Keychain is empty") { !phone.isOn && secrets.fussy.phone == .missing && phone.problem == nil }
        expect(hands.find("Step 4") != nil && model.toast?.undo != nil, "and it starts from the beginning, with a way back")
        model.undo()
        await eventually("a slip of the finger costs nothing") { phone.isOn && access.map { secrets.fussy.phone == .ready($0) } == true }
        phone.disconnect()
        await eventually("(disconnected)") { !phone.isOn }
        secrets.fussy.refuses = true
        model.undo()
        await eventually("even when the Keychain is in the way, the codes are not lost") { !phone.isOn && phone.user == codes.user && phone.token == codes.token && phone.key == key && phone.problem != nil }

        // What lies on the clipboard for how long
        phone.keyTime = 0.4
        phone.copyKey()
        expect(board.pasteboardItems?.map(\.types) == [[confidential, .string]], "a key is marked as confidential, and that is the first thing to be seen of it", "\(board.pasteboardItems?.map(\.types) ?? [])")
        await pause(250)
        phone.copyKey()
        await pause(250)
        expect(copied == phone.key, "copied once more, it stays for as long again")
        await eventually("then it is taken off", seconds: 2) { board.pasteboardItems?.isEmpty != false }
        expect(phone.keyLeaves == nil, "and nothing goes on running for it")
        func copy(_ text: String) { board.clearContents(); board.setString(text, forType: .string) }
        phone.copyKey()
        copy("Something of the user’s own")
        await pause(600)
        expect(copied == "Something of the user’s own" && phone.keyLeaves == nil, "what somebody has copied since is none of its business", copied ?? "nothing")
        phone.keyTime = 180
        phone.copyKey(); controller.stop()
        expect(copied == nil && phone.keyLeaves == nil, "quitting takes it off at once", copied ?? "")
        phone.copyKey()
        expect(copied == nil, "and after that nothing is put there any more")
        copy("Something of the user’s own"); phone.stop()
        expect(copied == "Something of the user’s own", "what isn’t from here stays, then too")
        board.releaseGlobally()
        finish(controller)
        expect(!secrets.heldUpMain, "the Keychain never holds up the main thread")
    }

    // MARK: Somebody leaves

    private static func leavingTheMac() async throws {
        let line = PretendPhone(), who = Somebody(), secrets = PhoneSecrets(), controller = try await open(line, who, secrets: secrets), phone = controller.phone, store = controller.store, model = controller.model
        var sent: Int { line.got.count - 1 }    // the first one was the test
        /// Nobody is here for a while, and then they are back.
        func leave() async { who.idle = { 500 }; phone.look(); await quiet(phone); who.idle = { 0 } }
        expect(phone.nextLook == nil, "while nothing waits, nothing runs")

        // Here, and then not
        who.idle = { 50 }
        let alert = try noticed(controller, "The export failed", "Twice in a row", link: "https://ci.example.com/exports/7")
        controller.announce([alert])
        await settled()
        expect(sent == 0 && looks(phone, in: 70), "while somebody is here it waits until the earliest moment they could have left", "\(phone.nextLook?.timeIntervalSinceNow ?? -1)")
        who.idle = { 0 }
        phone.look()
        expect(looks(phone, in: 120), "which moves on with everything they touch")
        who.idle = { 120 }
        phone.look()
        await eventually("after two minutes it goes") { sent == 1 }
        expect(line.got.last == PhoneMessage(title: "The export failed", text: "Twice in a row\nRows: 4,711", link: "https://ci.example.com/exports/7", date: alert.createdAt), "in the same words as in the bubble", "\(line.got.last.map { "\($0)" } ?? "")")
        phone.look(isGone: true); await leave()
        expect(sent == 1 && phone.nextLook == nil && controller.notes.count == 1, "once, while it stays unanswered here")
        controller.announce([alert]); await leave()
        expect(sent == 1 && phone.nextLook == nil, "even if it comes up again")
        controller.notes.forEach(controller.dismiss)

        // With the real clock, only faster
        let touched = Date.now
        (phone.patience, who.idle) = (0.5, { Date.now.timeIntervalSince(touched) })
        controller.announce([try noticed(controller, "By itself")])
        await pause(250)
        expect(sent == 1, "(not yet)")
        await eventually("nobody has to call: it notices by itself") { sent == 2 }
        expect(line.times.last.map { $0.timeIntervalSince(touched) >= 0.5 } == true, "and not too early")
        (phone.patience, who.idle) = (120, { 0 })
        controller.notes.forEach(controller.dismiss)

        // Already gone
        who.isHere = false
        controller.announce([try noticed(controller, "While it is locked")])
        await eventually("behind a locked screen it goes at once") { sent == 3 }
        who.isHere = true
        controller.notes.forEach(controller.dismiss)
        controller.announce([try noticed(controller, "Just before")])
        await settled()
        phone.look(isGone: true)
        who.isHere = false
        await eventually("and in the moment it is locked") { sent == 4 }
        who.isHere = true
        controller.notes.forEach(controller.dismiss)

        // Answered in time
        let ways: [(String, (Alert) -> Void)] = [
            ("closed", { alert in controller.notes.filter { $0.alerts == [alert.id] }.forEach(controller.dismiss) }),
            ("read in the list", { store.markAlertSeen($0.id) }),
            ("cleared from the list", { _ in store.clearAlerts() }),
        ]
        for (name, deal) in ways {
            let alert = try noticed(controller, "Dealt with")
            controller.announce([alert]); await settled()
            expect(phone.nextLook != nil, "(it waits)")
            deal(alert)
            await leave()
            expect(sent == 4 && phone.nextLook == nil, "an alert that was \(name) is not sent", "\(line.got.map(\.title))")
            controller.notes.forEach(controller.dismiss)
        }
        let more: [(String, (Reminder) -> Void)] = [
            ("ticked off", { model.finish($0) }), ("snoozed", { model.snooze($0, .hour) }), ("deleted", { model.delete(.reminder($0.id), name: "Reminder") }),
            ("closed", { reminder in controller.notes.filter { $0.reminders.contains { $0.id == reminder.id } }.forEach(controller.dismiss) }),
            ("moved", { var later = $0; later.due = Due(.now.addingTimeInterval(86400), hasTime: true, calendar: store.calendar); store.updateReminder(later) }),
        ]
        for (name, deal) in more {
            guard let reminder = ring(controller, "Dealt with") else { return expect(false, "a reminder rings") }
            await settled()
            expect(phone.nextLook != nil && controller.notes.count == 1, "(it waits)")
            deal(reminder)
            await leave()
            expect(sent == 4 && phone.nextLook == nil, "a reminder that was \(name) is not sent", "\(line.got.map(\.title))")
            store.delete(.reminder(reminder.id)); controller.notes.forEach(controller.dismiss)
        }
        // Corrected while it waits
        if let reminder = ring(controller, "Call the plumber", notes: "About the sink"), let due = reminder.due {
            var other = reminder; (other.title, other.notes) = ("Call the electrician", "About the lamp")
            await settled(); store.updateReminder(other); await leave()
            expect(sent == 5 && line.got.last == PhoneMessage(title: "Call the electrician", text: "About the lamp", date: due.date(calendar: store.calendar)), "what goes out is what it says by then", "\(line.got.last.map { "\($0)" } ?? "")")
            store.delete(.reminder(reminder.id)); controller.notes.forEach(controller.dismiss)
        } else { expect(false, "a reminder rings") }

        // Good news leaves by itself, but only when somebody is there to hear it.
        let good = try noticed(controller, "Passed", level: .good)
        controller.say(SpeechNote(title: good.title, lasts: 0.1, alerts: [good.id])); controller.tellPhone(.init(alert: good.id))
        await eventually("(good news passes)") { controller.notes.isEmpty }
        await leave()
        expect(sent == 5, "good news that was heard is not sent")

        // Answered while it is on its way
        line.answer(.failed("The connection dropped.", mayHaveArrived: true)); line.holdUp(true)
        controller.announce([try noticed(controller, "Too late")]); await settled()
        who.idle = { 500 }; phone.look()
        await eventually("(it is on its way)") { sent == 6 }
        controller.notes.forEach(controller.dismiss); who.idle = { 0 }
        line.holdUp(false)
        await settled()
        expect(phone.nextLook == nil && phone.problem != nil, "what is answered while it is on its way is not tried again")
        phone.wakePause = 0; phone.wake()

        // Links
        for (link, wanted) in [("file:///tmp/report.pdf", nil), ("wispr-flow://open/notetaker/shared/abc", nil), ("http://example.com/a", "http://example.com/a")] as [(String, String?)] {
            controller.announce([try noticed(controller, "Link", link: link)]); await leave()
            let request = line.got.last.flatMap { Pushover().request($0, with: line.accesses[0]) }
            expect((request.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self).contains("&url=") } ?? false) == (wanted != nil), "only web addresses go along", link)
            controller.notes.forEach(controller.dismiss)
        }

        // Nothing but alerts and reminders
        let before = line.got.count
        who.isHere = false
        controller.say(SpeechNote(title: "Saved to Ideas", lasts: 0.2))
        controller.say(SpeechNote(title: "Your data was repaired", text: "It was damaged."))
        store.addIssue(title: "Still open", project: store.projects[0].id, column: store.columns(of: store.projects[0].id)[1].id)
        controller.wrapUp()
        controller.model.actions.tryFestival(.christmas)
        model.addIdea("An idea"); model.addReminder(QuickParse().reminder("water the plants tomorrow at 9"))
        phone.look(isGone: true); await pause(400)
        expect(line.got.count == before && phone.nextLook == nil, "remarks, greetings and the question at the end of the day stay here", "\(line.got.dropFirst(before).map(\.title))")
        who.isHere = true
        controller.notes.forEach(controller.dismiss)

        // Several
        func several(_ count: Int) throws { controller.announce(try (1...count).map { try noticed(controller, "Number \($0)") }) }
        try several(3)
        await leave()
        expect(line.got.dropFirst(before).map(\.title) == ["Number 1", "Number 2", "Number 3"], "up to three go one by one", "\(line.got.dropFirst(before).map(\.title))")
        controller.notes.forEach(controller.dismiss)
        try several(3); ring(controller, "And a reminder")
        await leave()
        expect(line.got.count == before + 4 && line.got.last?.title == "4 things are waiting for you" && line.got.last?.text == "Number 1\nNumber 2\nNumber 3\nAnd a reminder", "more of them become one message", "\(line.got.last.map { "\($0)" } ?? "")")
        phone.look(isGone: true); await leave()
        expect(line.got.count == before + 4, "and that was all of them")
        controller.notes.forEach(controller.dismiss)
        who.isHere = false
        try several(11)
        await eventually("many at once as well") { line.got.count == before + 5 }
        expect(line.got.last.map { $0.title == "11 things are waiting for you" && $0.text.hasSuffix("Number 8\nand 3 more") } == true, "with as many as there is room for", line.got.last?.text ?? "")
        controller.notes.forEach(controller.dismiss); store.markAlertsSeen()

        // Every day, although it is never ticked off
        store.reminders.forEach { store.delete(.reminder($0.id)) }
        let start = Due(Date.now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar)
        guard let pills = store.addReminder(title: "Pills", due: start, repeats: .daily, notes: "With water") else { return expect(false, "a reminder is added") }
        let rings = ReminderPlan.rings(for: store.reminders, now: .now, calendar: store.calendar).map(\.date)
        for day in 0..<3 {
            controller.lookAtClock(now: rings[day].addingTimeInterval(1)); await settled()
            expect(line.got.count == before + 6 + day && line.got.last == PhoneMessage(title: "Pills", text: "With water", date: rings[day]) && controller.notes.count == 1, "a daily reminder goes out every day", "day \(day): \(line.got.count - before)")
            controller.lookAtClock(now: rings[day].addingTimeInterval(1.5)); await settled()
        }
        expect(line.got.count == before + 8, "once a day")
        who.isHere = true
        for day in 3..<8 { controller.lookAtClock(now: rings[day].addingTimeInterval(1)); await settled() }
        await leave()
        func dose(_ ring: Int) -> PhoneMessage { PhoneMessage(title: "Pills", text: "With water", date: rings[ring]) }
        expect(line.got.count == before + 9 && line.got.last == dose(7), "five days that piled up are one message about the last of them", "\(line.got.count - before) \(line.got.last?.title ?? "")")
        controller.lookAtClock(now: rings[7].addingTimeInterval(2)); controller.lookAtClock(now: rings[12].addingTimeInterval(1)); await settled()
        await leave()
        expect(line.got.count == before + 10 && line.got.last == dose(12), "the same after days with the lid closed", "\(line.got.count - before) \(line.got.last?.title ?? "")")
        store.delete(.reminder(pills)); controller.notes.forEach(controller.dismiss)

        // The list of alerts is open, but nobody is there to read it
        controller.showPanel(.watch); model.watchPage = .alerts
        await eventually("(everything on it has been read)") { !store.alerts.contains { !$0.seen } }
        who.isHere = false
        model.now = .now; await settled()
        line.answer(.failed("This Mac is offline.", mayHaveArrived: false)); phone.pauses = [0.3]
        controller.announce([try noticed(controller, "On an open page")])
        await pause(150)
        expect(store.alerts.contains { !$0.seen }, "nobody has read what comes up on a page that somebody left open")
        await eventually("so it gets to the iPhone, whatever it takes") { line.got.count == before + 12 && line.got.last?.title == "On an open page" }
        who.isHere = true
        model.now = .now
        await eventually("and counts as read once somebody is back") { !store.alerts.contains { !$0.seen } }
        finish(controller)
        expect(phone.nextLook == nil && !secrets.heldUpMain, "nothing is left running")
    }

    /// They go one by one, and while one of them is on its way everything can change.
    private static func between() async throws {
        let line = PretendPhone(), who = Somebody(), secrets = PhoneSecrets(), controller = try await open(line, who, secrets: secrets), phone = controller.phone, store = controller.store
        let offline = PhoneOutcome.failed("This Mac is offline.", mayHaveArrived: false)
        var known = 1    // the first one was the test
        func went() -> [String] { defer { known = line.got.count }; return line.got.dropFirst(known).map(\.title) }
        func close(_ title: String) { controller.notes.filter { $0.title == title }.forEach(controller.dismiss) }
        func leave() async { who.idle = { 500 }; phone.look(); await quiet(phone); who.idle = { 0 } }
        /// These are waiting, somebody leaves, and the first of them is on its way.
        @discardableResult func takeOff(_ names: String..., answer: PhoneOutcome = .delivered) async throws -> [Alert] {
            controller.notes.forEach(controller.dismiss); store.markAlertsSeen()
            phone.wakePause = 0; phone.wake()
            line.answer(answer); line.holdUp(true)
            let alerts = try names.map { try noticed(controller, $0) }
            controller.announce(alerts); await settled()
            who.idle = { 500 }; phone.look()
            await eventually("(the first is on its way)") { line.got.count == known + 1 }
            return alerts
        }
        func land() async { line.holdUp(false); await quiet(phone) }

        // The Keychain can take as long as sending. In the meantime somebody comes back and deals with two of them.
        who.isHere = false; secrets.hold()
        let waiting = try ["Closed", "Read", "Later"].map { try noticed(controller, $0) }
        controller.announce(waiting)
        await eventually("(waiting for the Keychain)") { secrets.isReading }
        who.isHere = true; close("Closed"); store.markAlertSeen(waiting[1].id)
        secrets.release(); await quiet(phone)
        expect(went().isEmpty && looks(phone, in: 120), "somebody came back before the codes did")
        await leave()
        expect(went() == ["Later"], "only what is still open goes when they leave again")
        controller.notes.forEach(controller.dismiss)

        // Somebody comes back
        try await takeOff("One", "Two", "Three")
        who.idle = { 0 }; await land()
        expect(went() == ["One"] && looks(phone, in: 120), "whoever comes back while the first is on its way gets no more of them", "\(line.got.map(\.title))")
        close("Two"); await leave()
        expect(went() == ["Three"], "after leaving again, what is still open follows")

        // For a moment, just long enough to read. They came up while nobody was here.
        controller.notes.forEach(controller.dismiss); store.markAlertsSeen()
        let alerts = try ["One", "Two", "Three"].map { try noticed(controller, $0) }
        who.idle = { 500 }; line.holdUp(true); controller.announce(alerts)
        await eventually("(the first is on its way)") { line.got.count == known + 1 }
        store.markAlertSeen(alerts[1].id); await land(); who.idle = { 0 }
        expect(went() == ["One", "Three"], "nor does what was read in the meantime", "\(line.got.map(\.title))")

        // Or is here all the time
        phone.isAlways = true
        try await takeOff("One", "Two", "Three")
        close("Two"); await land()
        expect(went() == ["One", "Three"], "what is closed while another one is on its way stays here")
        phone.isAlways = false

        // More of them arrive
        try await takeOff("One", "Two")
        controller.announce(try ["Three", "Four", "Five"].map { try noticed(controller, $0) }); await settled()
        await land()
        expect(went() == ["One", "4 things are waiting for you"] && line.got.last?.text == "Two\nThree\nFour\nFive", "what arrives in the meantime counts for the next one", "\(line.got.map(\.title))")
        // Or become fewer
        phone.pauses = [0.2]
        let four = try await takeOff("One", "Two", "Three", "Four", answer: offline)
        four.prefix(2).forEach { store.markAlertSeen($0.id) }
        await land(); await eventually("(it tries again)") { line.got.count == known + 3 }
        expect(went() == ["4 things are waiting for you", "Three", "Four"], "of a list that didn’t get through only what is still open follows, one by one then")

        // The pause after a failure is for all of them
        phone.pauses = [15]
        for answer in [offline, .failed("The connection dropped.", mayHaveArrived: true), .refused("Pushover says: no.")] {
            try await takeOff("One", "Two", "Three", answer: answer)
            controller.announce([try noticed(controller, "Four")]); await settled()
            await land()
            phone.look(isGone: true); await quiet(phone)
            phone.isAlways = true; phone.isAlways = false; await quiet(phone)
            controller.announce([try noticed(controller, "Five")]); await quiet(phone)
            controller.lookAtClock(); await quiet(phone)
            expect(went() == ["One"] && looks(phone, in: 15), "after a failure all of them wait, and nothing gets them to hurry", "\(line.got.map(\.title)) \(phone.nextLook?.timeIntervalSinceNow ?? -1)")
        }

        // A reminder rings again before the last time got through.
        let start = Due(Date.now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar)
        controller.notes.forEach(controller.dismiss); store.markAlertsSeen()
        guard let pills = store.addReminder(title: "Pills", due: start, repeats: .daily) else { return expect(false, "a reminder is added") }
        let rings = ReminderPlan.rings(for: store.reminders, now: .now, calendar: store.calendar).map(\.date)
        phone.pauses = [0.2]; phone.wake(); line.answer(offline); line.holdUp(true)
        controller.lookAtClock(now: rings[0].addingTimeInterval(1))
        await eventually("(it is on its way)") { line.got.count == known + 1 }
        controller.lookAtClock(now: rings[1].addingTimeInterval(1)); await settled()
        await land(); await pause(500)
        expect(line.got.dropFirst(known).map(\.date) == [rings[0], rings[1]], "a reminder that rings again before it got through goes once more, not twice", "\(line.got.dropFirst(known).map(\.date))")
        _ = went(); store.delete(.reminder(pills)); controller.notes.forEach(controller.dismiss)

        // Disconnected, by mistake
        try await takeOff("One", "Two", "Three", answer: offline)
        phone.disconnect()
        await eventually("(disconnected)") { !phone.isOn }
        await land()
        expect(went() == ["One"] && phone.nextLook == nil && phone.problem == nil, "once it is disconnected nothing follows")
        close("Two"); controller.model.undo()
        await eventually("(connected again)") { phone.isOn }
        await quiet(phone); await settled()
        expect(went() == ["One", "Three"], "taken back, nothing is lost that still waits", "\(line.got.map(\.title))")
        // And for good
        try await takeOff("From before", "This too", answer: offline)
        phone.disconnect()
        await eventually("(disconnected)") { !phone.isOn }
        await land(); _ = went()
        (phone.user, phone.token) = codes; phone.connect()
        await eventually("(connected anew)") { phone.isOn && !phone.isBusy }
        phone.look(isGone: true); await quiet(phone)
        expect(went() == ["Verso can reach you here"] && phone.nextLook == nil, "a new connection begins with what comes after it", "\(line.got.map(\.title))")
        // Even if something from before only lands by then
        try await takeOff("Still in the air", answer: offline)
        phone.disconnect()
        await eventually("(disconnected)") { !phone.isOn }
        _ = went(); line.holdUp(true, only: "Still in the air")
        (phone.user, phone.token) = codes; phone.connect()
        await eventually("(connected anew)") { phone.isOn && !phone.isBusy }
        line.holdUp(false); await pause(150)
        phone.look(isGone: true); await quiet(phone)
        expect(went() == ["Verso can reach you here"] && phone.nextLook == nil && phone.problem == nil, "nor does what was still in the air come back", "\(line.got.map(\.title)) \(phone.problem ?? "")")
        finish(controller)
        expect(!secrets.heldUpMain, "the Keychain never holds up the main thread")
    }

    /// The same when macOS shows everything.
    private static func withNotifications() async throws {
        let line = PretendPhone(), who = Somebody(), controller = try await open(line, who), phone = controller.phone, store = controller.store, notifier = controller.notifier as! FakeNotifier
        controller.prefs.usesBubble = false
        await controller.refreshPermission(); await settled()
        var sent: Int { line.got.count - 1 }
        func leave() async { who.idle = { 500 }; phone.look(); await settled(); who.idle = { 0 } }

        controller.announce([try noticed(controller, "First")]); await settled()
        expect(notifier.posted.map(\.title) == ["First"] && controller.notes.isEmpty && sent == 0 && phone.nextLook != nil, "macOS shows it, and it waits")
        await leave()
        expect(sent == 1 && line.got.last?.title == "First", "until nobody is here")
        controller.announce([try noticed(controller, "Read")]); await settled()
        store.markAlertsSeen(); await leave()
        expect(sent == 1, "unless it was read")
        let soon = Date.now.addingTimeInterval(3600)
        func rung(_ title: String) -> (id: Int, rang: String) {
            let id = store.addReminder(title: title, due: Due(soon, hasTime: true, calendar: store.calendar)) ?? 0, ring = ReminderPlan.rings(for: store.reminders.filter { $0.id == id }, now: .now, calendar: store.calendar)[0]
            controller.lookAtClock(now: .now); controller.lookAtClock(now: ring.date.addingTimeInterval(1))
            return (id, ring.rang)
        }
        let first = rung("Call back"); await settled()
        expect(notifier.hasBooked(ReminderPlan.rings(for: store.reminders, now: .now, calendar: store.calendar)[0]) && controller.notes.isEmpty, "(macOS rings)")
        await leave()
        expect(sent == 2 && line.got.last?.title == "Call back", "a reminder that macOS rings goes as well", "\(line.got.map(\.title))")
        store.delete(.reminder(first.id))
        for (name, answer) in [("Done", { .finishReminder($0.id, rang: $0.rang) }), ("opened", { .openReminder($0.id) })] as [(String, ((id: Int, rang: String)) -> NotificationResponse)] {
            let reminder = rung("Answer me"); await settled()
            controller.respond(to: answer(reminder)); await leave()
            expect(sent == 2, "but not when its notification was answered: \(name)")
            store.delete(.reminder(reminder.id)); controller.closePanel()
        }
        controller.announce(try (1...5).map { try noticed(controller, "Number \($0)") }); await settled()
        expect(notifier.summaries.count == 1, "(many are one notification)")
        await leave()
        expect(sent == 3 && line.got.last?.title == "5 things are waiting for you", "and one message")

        // macOS turns it down after all, and Verso says it
        notifier.refuses = true
        controller.announce([try noticed(controller, "Turned down")]); await settled()
        expect(controller.notes.count == 1, "(Verso says it)")
        controller.notes.forEach(controller.dismiss); await leave()
        expect(sent == 3, "answering there counts too")
        finish(controller)
    }

    /// Birthdays, and what an assistant has answered.
    private static func backFromDaysOff() async throws {
        for count in [3, 4] {
            let line = PretendPhone(), who = Somebody(), controller = try await open(line, who), store = controller.store
            defer { finish(controller) }
            who.idle = { 500 }
            let before = line.got.count
            var sounds = [String]()
            controller.prefs.hasSound = true
            controller.playSound = { sounds.append($0) }
            var state = WatchState()
            state.seenItems = []
            state.gitlab = GitLabMemory(account: "team")
            guard let id = store.addWatch(name: "Build", source: .gitlab(server: "https://example.invalid"), rule: .everything, paused: true, state: state),
                  let watch = store.watches.first(where: { $0.id == id }) else { return expect(false, "a watch for builds") }
            controller.engine.longestWait = 0.1
            var finding = Finding(value: "things")
            finding.gitlab = state.gitlab
            finding.news = (1...count).map { News(id: "\($0)", alert: AlertDraft(title: "News \($0)", body: "", link: "https://example.invalid/\($0)")) }
            controller.engine.apply(WatchEngine.compare(.found(finding), .init(watch: watch, previous: nil, opened: [:], calendar: store.calendar, isBack: true)), to: watch)
            await eventually("the iPhone hears about \(count) things on return") { line.got.count > before }
            await quiet(controller.phone)
            let received = line.got.dropFirst(before)
            expect(sounds == ["Pop"], "one chime on return")
            if count == 3 { expect(received.count == 3, "three alerts go separately") }
            else {
                expect(received.count == 1 && (1...count).allSatisfy { received.first?.text.contains("News \($0)") == true }, "four alerts go together")
            }
        }
    }

    private static func others() async throws {
        try await backFromDaysOff()
        let line = PretendPhone(), who = Somebody(), secrets = PhoneSecrets(), controller = try await open(line, who, secrets: secrets), phone = controller.phone, store = controller.store, desk = controller.model.calendars
        let mac = PretendCalendars(), today = Due(.now, hasTime: false, calendar: store.calendar)
        (mac.allowed, mac.accounts) = (.full, [PretendCalendars.google])
        mac.events = [PretendCalendars.event("Priya's birthday", today.text, calendar: store.calendar)]
        (desk.source, desk.patience) = (mac, .milliseconds(40))
        controller.prefs.calendarChoices.accounts = [PretendCalendars.google.id: .init(PretendCalendars.google, .personal)]
        controller.prefs.dayProfile = .init(profile: .personal, day: WrapUp.day(.now, store.calendar))
        await desk.look()
        await eventually("(a birthday is said)") { controller.notes.map(\.title) == ["Priya’s birthday is today"] }
        await settled()
        expect(line.got.count == 1, "while somebody is here it stays here")
        who.idle = { 500 }; phone.look()
        await eventually("a birthday reaches whoever has left") { line.got.count == 2 && line.got.last?.title == "Priya’s birthday is today" }
        who.idle = { 0 }
        controller.notes.forEach(controller.dismiss)
        mac.events.append(PretendCalendars.event("Ben's birthday", today.text, calendar: store.calendar))
        await desk.look()
        await eventually("(another one)") { controller.notes.map(\.title) == ["Ben’s birthday is today"] }
        controller.notes.forEach(controller.dismiss)
        who.idle = { 500 }; phone.look(); await settled()
        expect(line.got.count == 2, "but not once it has been read here", "\(line.got.map(\.title))")
        who.idle = { 0 }

        // An entry gets another name while it waits. It is known by its id and by its name, and Verso can't tell which is which.
        func entry(_ name: String, _ id: String) -> CalendarEvent { PretendCalendars.event("\(name)'s birthday", today.text, id: id, calendar: store.calendar) }
        func leave() async { who.idle = { 500 }; phone.look(); await quiet(phone); who.idle = { 0 } }
        for (i, (before, after)) in [("Mina", "Minoo"), ("Omar", "Omari"), ("Tara", "Tarani"), ("Uma", "Umadevi"), ("Leo", "Leonie"), ("Noor", "Noora")].enumerated() {
            mac.events = [entry(before, "entry \(i)")]; await desk.look()
            await eventually("(it is said)") { controller.notes.map(\.title) == ["\(before)’s birthday is today"] }
            let said = Date.now, count = line.got.count
            await pause(120)
            mac.events = [entry(after, "entry \(i)")]; await desk.look()
            await eventually("(in its new words)") { controller.notes.map(\.title) == ["\(after)’s birthday is today"] }
            await leave()
            expect(line.got.dropFirst(count).map(\.title) == ["\(after)’s birthday is today"], "an entry goes out in the words it has by then", "\(line.got.dropFirst(count).map(\.title))")
            expect(line.got.last.map { $0.date <= said } == true, "with the time at which it first came up")
            controller.notes.forEach(controller.dismiss)
        }

        // Private, and it is time for work before anybody leaves
        mac.events = [entry("Ravi", "private")]; await desk.look()
        await eventually("(a private one is said)") { controller.notes.map(\.title) == ["Ravi’s birthday is today"] }
        let said = Date.now, gone = line.got.count
        await pause(120)
        desk.chosen = .work; await settled()
        await leave()
        expect(line.got.count == gone && phone.nextLook == nil && controller.notes.isEmpty, "nothing private goes out during work, and nothing runs for it", "\(line.got.dropFirst(gone).map(\.title))")
        who.idle = { 500 }
        desk.chosen = .personal
        await eventually("after work it follows by itself") { line.got.count == gone + 1 && line.got.last?.title == "Ravi’s birthday is today" }
        expect(line.got.last.map { $0.date > said } == true && controller.notes.count == 1, "like the dialog, which has come back as well")
        who.idle = { 0 }; controller.notes.forEach(controller.dismiss)

        // The same goes for private mail.
        let mailbox = store.addWatch(name: "Mail", source: .mail(address: "anna@gmail.com", picks: MailPicks(profile: .personal)), rule: .everything, paused: true) ?? 0
        func letter(from sender: String) { if let alert = store.record(mailbox, state: WatchState(), draft: AlertDraft(title: sender, body: "Hello", link: "https://mail.google.com/mail/")) { controller.announce([alert]) } }
        letter(from: "Mum")
        await leave()
        expect(line.got.last.map { $0.title == "Mum" && $0.text == "Hello" && $0.link == "https://mail.google.com/mail/" } == true, "mail reaches whoever has left", "\(line.got.last?.title ?? "none")")
        controller.notes.forEach(controller.dismiss)
        let beforeWork = line.got.count
        secrets.hold(); who.isHere = false
        letter(from: "Private")
        await eventually("(waiting for the Keychain)") { secrets.isReading }
        desk.chosen = .work; await settled()
        secrets.release(); await quiet(phone)
        expect(line.got.count == beforeWork, "work began while the Keychain was busy")
        desk.chosen = .personal
        await eventually("the private mail follows after work") { line.got.last?.title == "Private" }
        who.isHere = true; controller.notes.forEach(controller.dismiss)
        let letters = line.got.count
        desk.chosen = .work; await settled()
        letter(from: "Dad")
        await leave()
        expect(line.got.count == letters && phone.nextLook == nil, "private mail doesn’t during work")
        who.idle = { 500 }
        desk.chosen = .personal
        await eventually("and follows after it") { line.got.count == letters + 1 && line.got.last?.title == "Dad" }
        who.idle = { 0 }; controller.notes.forEach(controller.dismiss)

        // The lid is closed, and what the calendars said is asked for once more
        mac.events = [entry("Vera", "late")]; await desk.look()
        await eventually("(one is waiting)") { controller.notes.map(\.title) == ["Vera’s birthday is today"] }
        phone.wakePause = 0
        controller.sleep()
        let looks = mac.looks
        expect(line.got.last?.title == "Vera’s birthday is today", "what the calendars had to say goes before the Mac sleeps")
        await pause(250)
        expect(mac.looks == looks, "and nobody reads them while it does", "\(mac.looks - looks) times")
        phone.wake(); controller.lookAtClock(); await settled()
        controller.notes.forEach(controller.dismiss)

        // An assistant
        func answer(_ question: String, _ text: String) -> Int {
            guard let new = store.ask(question, in: nil, begins: (.t3code, "/p")) else { return 0 }
            store.setAnswer(new.answer, in: new.chat, text, .done, isUnread: true)
            if let chat = store.chats.first(where: { $0.id == new.chat }), let said = store.messages(of: new.chat).last { controller.model.ask.answered(chat, said) }
            return new.chat
        }
        who.idle = { 500 }
        _ = answer("Fix the login", "**Fixed.**\n\n- one test added")
        await eventually("an answer reaches them as well") { line.got.last.map { $0.title == "Fix the login" && $0.text == "Fixed.\n• one test added" } ?? false }
        let count = line.got.count
        who.idle = { 0 }
        let chat = answer("And the tests", "All green.")
        await settled()
        expect(line.got.count == count && controller.notes.contains { $0.title == "And the tests" }, "(here again, it is said here)")
        store.markChatRead(chat)
        who.idle = { 500 }; phone.look(); await settled()
        expect(line.got.count == count, "not one that somebody has looked at")
        who.idle = { 0 }
        _ = answer("Once more", "Still green.")
        controller.notes.forEach(controller.dismiss)
        who.idle = { 500 }; phone.look(); await settled()
        expect(line.got.count == count, "or has put away")

        who.idle = { 60 }
        _ = answer("First question", "Yes.")
        await settled()
        who.idle = { 90 }
        _ = answer("Second question", "No.")
        await settled()
        who.idle = { 500 }; phone.look(); await settled()
        expect(Set(line.got.suffix(2).map(\.title)) == ["First question", "Second question"], "a new answer doesn’t settle the one it replaces")

        // Over a restart. The calendars are only read a moment after it.
        who.idle = { 0 }
        let home = store.home
        mac.events = [entry("Yara", "told already")]; await desk.look()
        await eventually("(it is said)") { controller.notes.contains { $0.title == "Yara’s birthday is today" } }
        await leave()
        expect(line.got.last?.title == "Yara’s birthday is today", "(this one is told before it)")
        mac.events.append(entry("Zara", "over a restart")); await desk.look()
        await eventually("(it is said)") { controller.notes.contains { $0.title == "Zara’s birthday is today" } }
        _ = answer("Is it done", "It is.")
        await settled()
        let before = Date.now
        crash(controller)
        mac.events[0] = entry("Yarina", "told already")
        await pause(150)
        let fresh = PretendPhone(), next = try await makeController(demo: false, at: home, secrets: secrets, pushover: fresh)
        (next.prefs.usesBubble, next.prefs.wrapsUp, next.prefs.celebrates, next.isHere, next.idleTime) = (true, false, false, { true }, { 500 })
        (next.model.calendars.source, next.model.calendars.patience) = (mac, .milliseconds(40))
        next.start()
        await eventually("what waits goes after a crash") { Set(fresh.got.map(\.title)) == ["Zara’s birthday is today", "Is it done"] }
        await quiet(next.phone); await settled()
        expect(fresh.got.count == 2 && fresh.got.allSatisfy { $0.date <= before }, "once, with the time from before, and nothing twice that has another name by now", "\(fresh.got.map { ($0.title, $0.date.timeIntervalSince(before)) })")
        finish(next)
        finish(controller)
    }

    private static func always() async throws {
        let line = PretendPhone(), who = Somebody(), controller = try await open(line, who), phone = controller.phone
        var planes = 0
        let plane = phone.sent
        phone.sent = { planes += 1; plane() }
        controller.announce([try noticed(controller, "Before")]); await settled()
        expect(line.got.count == 1 && planes == 0, "(it waits)")
        phone.isAlways = true
        await eventually("what waits goes as soon as that is chosen") { line.got.count == 2 && planes == 1 }
        controller.announce([try noticed(controller, "At once")])
        await eventually("from then on everything goes at once") { line.got.last?.title == "At once" && planes == 2 }
        expect(controller.notes.count == 2, "and is said here all the same")
        controller.showPanel(.watch); controller.model.watchPage = .alerts; await pause(300)
        controller.announce([try noticed(controller, "Read right away")])
        await eventually("even when it is read the moment it arrives") { line.got.last?.title == "Read right away" }
        await settled()
        controller.announce(try ["First", "Second", "Third"].map { try noticed(controller, $0) })
        await eventually("several of them too") { line.got.suffix(3).map(\.title) == ["First", "Second", "Third"] }
        await quiet(phone)
        expect(planes == 4, "with one paper plane for all that go together", "\(planes)")
        controller.closePanel()
        who.isHere = false
        controller.announce([try noticed(controller, "To nobody")])
        await eventually("(sent)") { line.got.last?.title == "To nobody" }
        await settled()
        expect(planes == 4, "the paper plane is only for somebody who is here to see it", "\(planes)")
        who.isHere = true

        // The plane itself, for a character who has one
        let icon = controller.iconWindow, sheet = try Sheets.save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 1600, height: 700)), controller.store.home.root.appending(path: "send.png"))
        controller.notes.forEach(controller.dismiss)
        controller.wardrobe.usePose(.send, sheet)
        await eventually("(it is tried on)") { icon.isPerforming }
        await eventually("(and over)") { !icon.isPerforming }
        phone.test()
        await eventually("which he then really throws") { icon.isPerforming }
        icon.endPerformance()
        finish(controller)
    }

    // MARK: When it doesn't work

    private static func troubles() async throws {
        let line = PretendPhone(), who = Somebody(), secrets = PhoneSecrets(), controller = try await open(line, who, secrets: secrets), phone = controller.phone
        expect(phone.pauses == [15, 60, 300, 900], "the pauses get longer")
        var titles: [String] { line.got.dropFirst().map(\.title) }
        let offline = PhoneOutcome.failed("This Mac is offline.", mayHaveArrived: false), unsure = PhoneOutcome.failed("The connection dropped.", mayHaveArrived: true), no = PhoneOutcome.refused("Pushover says: no.")
        who.isHere = false

        line.answer(offline)
        controller.announce([try noticed(controller, "Patience")]); await settled()
        expect(titles == ["Patience"] && looks(phone, in: 15) && phone.problem == "This Mac is offline. Verso tries again by itself.", "after a failure it waits for 15 seconds", "\(phone.nextLook?.timeIntervalSinceNow ?? -1) \(phone.problem ?? "")")
        controller.announce([try noticed(controller, "Another")]); phone.look(isGone: true); await settled()
        expect(titles == ["Patience"] && looks(phone, in: 15), "and nothing gets it to hurry")
        controller.notes.forEach(controller.dismiss); phone.look()
        expect(phone.nextLook == nil, "once nobody wants it any more, it gives up")

        phone.wakePause = 0; phone.wake()
        phone.pauses = [0.1, 0.25, 0.4, 0.55]
        line.answer(offline, offline, offline, offline, offline, offline)
        let count = line.got.count
        controller.announce([try noticed(controller, "Again and again")])
        await eventually("it goes on for as long as it takes") { line.got.count == count + 7 && phone.problem == nil }
        let gaps = zip(line.times.dropFirst(count), line.times.dropFirst(count + 1)).map { $1.timeIntervalSince($0) }
        expect(zip(gaps, [0.1, 0.25, 0.4, 0.55, 0.55, 0.55]).allSatisfy { $0 >= $1 && $0 < $1 + 0.2 }, "with longer and longer pauses", "\(gaps)")
        controller.notes.forEach(controller.dismiss)

        phone.pauses = [0.05]
        line.answer(unsure, unsure, unsure, unsure)
        controller.announce([try noticed(controller, "Perhaps")]); await pause(500)
        expect(titles.count { $0 == "Perhaps" } == 3 && phone.nextLook == nil, "what may have arrived is tried three times and no more", "\(titles.count { $0 == "Perhaps" })")
        line.answer(offline, unsure, offline, unsure, offline, unsure, unsure)
        controller.notes.forEach(controller.dismiss); phone.wake()
        controller.announce([try noticed(controller, "Now and then")]); await pause(900)
        expect(titles.count { $0 == "Now and then" } == 6 && phone.nextLook == nil, "whatever happens in between", "\(titles.count { $0 == "Now and then" })")
        controller.notes.forEach(controller.dismiss); phone.wake()

        // Three of them, and the second one runs into trouble
        line.answer(.delivered, offline)
        controller.announce([try noticed(controller, "One"), try noticed(controller, "Two"), try noticed(controller, "Three")])
        await eventually("one that fails holds up the rest, and nothing is lost or doubled") { titles.suffix(4) == ["One", "Two", "Two", "Three"] }
        controller.notes.forEach(controller.dismiss)

        // Pushover says no
        line.answer(no, no, .delivered, no)
        controller.announce([try noticed(controller, "Unwanted")])
        await eventually("a refusal is said") { controller.notes.contains { $0.title == "That didn’t reach your iPhone" && $0.text == "Pushover says: no." && $0.choices.map(\.title) == ["Settings"] } }
        await pause(200)
        expect(titles.count { $0 == "Unwanted" } == 1 && phone.nextLook == nil && phone.problem == "Pushover says: no.", "and the message is not tried again")
        controller.announce([try noticed(controller, "Next")])
        await eventually("the next one gets its own chance") { titles.last == "Next" }
        await settled()
        expect(controller.notes.count { $0.title == "That didn’t reach your iPhone" } == 1, "without a second complaint")
        controller.announce([try noticed(controller, "Works")])
        await eventually("(this one works)") { titles.last == "Works" && phone.problem == nil }
        controller.announce([try noticed(controller, "Broken again")])
        await eventually("after it has worked, a new refusal is said again") { controller.notes.count { $0.title == "That didn’t reach your iPhone" } == 2 }
        who.isHere = true
        controller.notes.filter { $0.title != "That didn’t reach your iPhone" }.forEach(controller.dismiss); await pause(300)
        if let bubble = controller.bubble, bubble.isVisible {
            await Hands(window: bubble).click("Settings", role: "AXButton")
            await eventually("its button leads there") { controller.panel?.isOpen == true && controller.model.showsSettings }
            await pause(400)
            let hands = controller.panel.map(Hands.init)
            expect(hands?.find("Pushover says: no.").map { controller.panel?.frame.contains($0.frame) == true } == true, "right to the reason")
        } else { expect(false, "the complaint can be seen") }
        controller.closePanel(); controller.notes.forEach(controller.dismiss)

        // The Keychain
        who.isHere = false; phone.wake()
        secrets.fussy.isLocked = true
        let before = line.got.count
        controller.announce([try noticed(controller, "Locked in")]); await pause(200)
        expect(line.got.count == before && phone.nextLook != nil && phone.problem?.contains("Your Keychain can’t be read right now.") == true, "with a locked Keychain it waits")
        secrets.fussy.isLocked = false
        await eventually("until it opens") { titles.last == "Locked in" }
        secrets.fussy.setPhone(nil)
        controller.announce([try noticed(controller, "Lost codes")])
        await eventually("codes that got lost are asked for again") { controller.notes.contains { $0.text.contains("missing from your Keychain") } }
        expect(titles.last == "Locked in" && phone.nextLook == nil, "and nothing goes out without them")
        finish(controller)
        expect(!secrets.heldUpMain, "the Keychain never holds up the main thread")
    }

    // MARK: Over a restart

    private static func restarts() async throws {
        let home = Home(root: FileManager.default.temporaryDirectory.appending(path: "verso-check-\(UUID().uuidString)", directoryHint: .isDirectory)), secrets = PhoneSecrets(), who = Somebody()
        var line = PretendPhone(), controller = try await open(line, who, secrets: secrets, at: home)
        /// Quit or crashed, and started again.
        func again(quits: Bool = false, bubble: Bool = true) async throws {
            if quits { controller.stop() }
            crash(controller)
            line = PretendPhone()
            controller = try await makeController(demo: false, at: home, secrets: secrets, pushover: line)
            (controller.prefs.usesBubble, controller.prefs.wrapsUp, controller.prefs.celebrates) = (bubble, false, false)
            controller.isHere = { who.isHere }; controller.idleTime = { who.idle() }
            controller.start(); controller.lookAtClock()
            await pause(150)
        }
        func leave() async { who.idle = { 500 }; controller.phone.look(); await settled(); who.idle = { 0 } }

        controller.announce([try noticed(controller, "Sent before")]); await leave()
        controller.announce([try noticed(controller, "Still waiting", "In all its words")]); ring(controller, "Ring", notes: "Twice"); await settled()
        controller.announce([try noticed(controller, "Closed before")]); await settled()
        controller.notes.filter { $0.title == "Closed before" }.forEach(controller.dismiss)
        expect(line.got.map(\.title) == ["Verso can reach you here", "Sent before"], "(one was sent, two are waiting)", "\(line.got.map(\.title))")
        let kept = controller.store.setting("phone.memory") ?? ""
        expect(kept.contains("alert") && kept.contains("rang") && !["Sent", "Still", "words", "Ring", "Twice"].contains(where: kept.contains), "what it remembers has no words in it", kept)
        try await again()
        expect(controller.phone.isOn && line.got.isEmpty && looks(controller.phone, in: 120), "after a crash it is still connected, and still waits")
        await leave()
        expect(line.got.map(\.title) == ["Still waiting", "Ring"] && line.got[0].text == "In all its words\nRows: 4,711" && line.got[1].text == "Twice", "then the rest goes, in full, and nothing twice", "\(line.got)")
        try await again(quits: true); await leave()
        expect(line.got.isEmpty && controller.notes.count == 3, "after quitting the same, although all of it is still unanswered here", "\(line.got.map(\.title)) \(controller.notes.map(\.title))")
        // It ended before it was noted down that this had been announced, so it rings once more.
        controller.notes.filter { !$0.reminders.isEmpty }.forEach(controller.dismiss)
        controller.store.set("alerts.until", String(Date.now.addingTimeInterval(-600).timeIntervalSince1970))
        try await again(); await leave()
        expect(line.got.isEmpty && controller.notes.contains { $0.title == "Ring" }, "a ring that comes up again after a crash is only heard here", "\(line.got.map(\.title)) \(controller.notes.map(\.title))")
        controller.notes.forEach(controller.dismiss)

        // As an older version has noted it down, without a time
        let earlier = try noticed(controller, "From an older version")
        controller.store.set("phone.memory", #"{"waiting":[{"about":{"alert":\#(earlier.id)},"tries":2}],"told":[]}"#)
        try await again(); line.answer(.failed("The connection dropped.", mayHaveArrived: true)); await leave()
        expect(line.got == [PhoneMessage(title: "From an older version", date: earlier.createdAt)] && controller.phone.nextLook == nil, "what an older version has left is understood", "\(line.got)")
        controller.phone.wakePause = 0; controller.phone.wake(); controller.notes.forEach(controller.dismiss)

        // Dealt with elsewhere, right before the end
        controller.announce([try noticed(controller, "Read")]); await settled()
        controller.store.markAlertsSeen()
        try await again(); await leave()
        expect(line.got.isEmpty && controller.phone.nextLook == nil, "what was read before the end stays here")

        // Quitting while still waiting for the codes leaves the alert for the next start.
        who.isHere = false; secrets.hold()
        let waiting = line
        controller.announce([try noticed(controller, "After quitting")])
        await eventually("(waiting for the Keychain)") { secrets.isReading }
        controller.phone.lastMinute = 0.05
        controller.stop(); secrets.release()
        try await again(); await quiet(controller.phone)
        expect(waiting.got.isEmpty && line.got.map(\.title) == ["After quitting"], "only the next start sends it")
        controller.notes.forEach(controller.dismiss)

        // It ends in the middle of sending
        line.holdUp(true); who.isHere = false
        let middle = line
        controller.announce(try ["In the middle", "Right behind it", "At the end"].map { try noticed(controller, $0) })
        await eventually("(it is on its way)") { middle.got.last?.title == "In the middle" }
        try await again(); controller.phone.look(isGone: true); await quiet(controller.phone)
        expect(line.got.map(\.title) == ["Right behind it", "At the end"], "what may have been sent in the last moment is not sent again, and the others are not lost", "\(line.got.map(\.title))")
        middle.holdUp(false)
        controller.notes.forEach(controller.dismiss)

        // Twice without an answer before it, once after it
        let unsure = PhoneOutcome.failed("The connection dropped.", mayHaveArrived: true)
        controller.phone.pauses = [0.05, 60]
        line.answer(unsure, unsure)
        controller.announce([try noticed(controller, "Third time")])
        await eventually("(two attempts)") { line.got.count { $0.title == "Third time" } == 2 }
        await settled()
        let old = controller
        (old.phone.isHere, old.phone.idleTime) = ({ true }, { 0 })
        try await again()
        controller.phone.pauses = [0.05]
        line.answer(unsure, unsure); controller.phone.look(isGone: true); await pause(300)
        expect(line.got.map(\.title) == ["Third time"] && controller.phone.nextLook == nil, "attempts are counted over a restart too", "\(line.got.count)")

        // Pushover said no, and it ended before anybody could read that
        controller.store.markAlertsSeen()
        for _ in 0..<2 {
            try await again()
            line.answer(.refused("Pushover says: no."))
            controller.announce([try noticed(controller, "Unwanted")])
            await eventually("a refusal is said again after a restart") { controller.notes.contains { $0.title == "That didn’t reach your iPhone" } }
            controller.store.markAlertsSeen()
        }
        // Quitting in the middle of it: what counts as told has really left
        line.holdUp(true)
        controller.phone.wakePause = 0; controller.phone.wake()
        let slow = line
        controller.announce([try noticed(controller, "On the way out")])
        await eventually("(it is on its way)") { slow.got.last?.title == "On the way out" }
        Task.detached { try? await Task.sleep(for: .milliseconds(200)); slow.holdUp(false) }
        let begin = Date.now
        controller.stop()
        expect((0.1...1.5).contains(Date.now.timeIntervalSince(begin)), "quitting waits for what has just been handed over, and no longer", "\(Date.now.timeIntervalSince(begin))")
        try await again(); await quiet(controller.phone)
        expect(line.got.isEmpty, "(it isn’t sent again)")
        // This time it doesn't get out, and that is clear before it ends.
        line.answer(.failed("This Mac is offline.", mayHaveArrived: false)); line.holdUp(true)
        let lost = line
        controller.announce(try ["Not out", "Behind it"].map { try noticed(controller, $0) })
        await eventually("(it is on its way)") { lost.got.map(\.title) == ["Not out"] }
        Task.detached { try? await Task.sleep(for: .milliseconds(200)); lost.holdUp(false) }
        try await again(quits: true); await quiet(controller.phone)
        expect(lost.got.count == 1 && line.got.map(\.title) == ["Not out", "Behind it"], "what didn’t get out before quitting follows after the next start", "\(lost.got.map(\.title)) \(line.got.map(\.title))")

        // A refusal in the last moment is nothing to begin talking about.
        line.answer(.refused("Pushover says: no.")); line.holdUp(true)
        let refused = line, talk = controller.notes.count + 1
        controller.announce([try noticed(controller, "Refused at the end")])
        await eventually("(it is on its way)") { refused.got.last?.title == "Refused at the end" }
        Task.detached { try? await Task.sleep(for: .milliseconds(100)); refused.holdUp(false) }
        controller.stop()
        expect(controller.notes.count == talk, "whoever quits is not held up with a complaint", "\(controller.notes.map(\.title))")
        try await again()

        // With macOS notifications nothing is left in a bubble to go by
        who.isHere = true
        controller.notes.forEach(controller.dismiss); controller.store.markAlertsSeen()
        controller.prefs.usesBubble = false; await controller.refreshPermission(); await settled()
        controller.announce([try noticed(controller, "Shown by macOS")]); await settled()
        try await again(bubble: false)
        expect(looks(controller.phone, in: 120) && controller.notes.isEmpty, "what macOS showed still waits after a restart", "\(controller.phone.nextLook?.timeIntervalSinceNow ?? -1)")
        await leave()
        expect(line.got.map(\.title) == ["Shown by macOS"], "and goes")

        // Years of it
        who.isHere = false
        (controller.phone.isOpen, controller.phone.words) = ({ _ in true }, { PhoneMessage(title: "\($0.alert ?? 0)") })
        for i in 0..<450 { controller.phone.offer(.init(alert: 100_000 + i), date: .now) }
        await eventually("(450 are one message)") { line.got.count == 2 }
        await settled()
        expect(line.got[1].title == "450 things are waiting for you" && (controller.store.setting("phone.memory")?.count ?? .max) < 5000, "it only remembers the latest", "\(controller.store.setting("phone.memory")?.count ?? -1) letters")
        finish(controller)
        expect(!secrets.heldUpMain, "the Keychain never holds up the main thread")
    }

    // MARK: The lid

    private static func lid() async throws {
        let line = PretendPhone(), who = Somebody(), secrets = PhoneSecrets(), controller = try await open(line, who, secrets: secrets), phone = controller.phone
        expect(phone.wakePause == 15 && phone.lastMinute == 5 && phone.patience == 120, "(as it is outside of a test)")
        func seconds(_ work: () -> Void) -> Double { let start = Date.now; work(); return Date.now.timeIntervalSince(start) }
        var planes = 0
        phone.sent = { planes += 1 }
        expect(seconds(controller.sleep) < 0.2, "with nothing to send, nothing keeps the Mac from sleeping")

        controller.announce([try noticed(controller, "One"), try noticed(controller, "Two"), try noticed(controller, "Three")])
        await settled()
        expect(line.got.count == 1 && phone.nextLook != nil, "(three are waiting)")
        // No other task gets a turn in between, so whatever it says here has really been waited for.
        controller.sleep()
        expect(line.got.map(\.title).dropFirst() == ["One", "Two", "Three"] && phone.nextLook == nil, "what waits goes in the last moment before it sleeps", "\(line.got.map(\.title))")
        await settled()
        expect(planes == 0, "without a paper plane that nobody would see")
        controller.notes.forEach(controller.dismiss)

        phone.lastMinute = 0.4
        line.holdUp(true)
        controller.announce([try noticed(controller, "Slow")]); await settled()
        let took = seconds(controller.sleep)
        expect(took >= 0.4 && took < 0.9 && line.got.last?.title == "Slow", "but not for longer than a moment", "\(took)")
        line.holdUp(false); await settled()
        controller.notes.forEach(controller.dismiss)

        // The main thread won't get another turn until sleep has had its chance.
        phone.lastMinute = 5; who.isHere = false; secrets.hold()
        controller.announce([try noticed(controller, "At the Keychain")])
        await eventually("(waiting for the Keychain)") { secrets.isReading }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { secrets.release() }
        controller.sleep()
        expect(line.got.last?.title == "At the Keychain", "the read that already began can finish while going to sleep")
        phone.wakePause = 0; phone.wake(); await quiet(phone)
        expect(line.got.count { $0.title == "At the Keychain" } == 1, "it only goes once")
        controller.notes.forEach(controller.dismiss)

        // One is on its way already, and another one has just come up
        phone.lastMinute = 5
        line.holdUp(true); who.isHere = false
        controller.announce([try noticed(controller, "On its way")]); await eventually("(it is on its way)") { line.got.last?.title == "On its way" }
        controller.announce([try noticed(controller, "Behind it")]); await settled()
        Task.detached { try? await Task.sleep(for: .milliseconds(200)); line.holdUp(false) }
        controller.sleep()
        expect(line.got.suffix(2).map(\.title) == ["On its way", "Behind it"] && phone.nextLook == nil, "what comes up behind another one still goes before it sleeps", "\(line.got.map(\.title))")
        await settled(); controller.notes.forEach(controller.dismiss)

        // The first of them takes too long, or doesn't get through. Then the others follow once it is awake.
        phone.wakePause = 0; phone.lastMinute = 0.3
        for (names, answer, isSlow) in [(["Too slow", "Second", "Third"], .delivered, true), (["Offline", "Second", "Third"], .failed("This Mac is offline.", mayHaveArrived: false), false)] as [([String], PhoneOutcome, Bool)] {
            who.isHere = true; phone.wake()
            controller.announce(try names.map { try noticed(controller, $0) }); await settled()
            let count = line.got.count
            line.answer(answer); line.holdUp(isSlow); who.isHere = false
            controller.sleep()
            line.holdUp(false); await quiet(phone); await settled()
            expect(line.got.dropFirst(count).map(\.title) == [names[0]] && phone.nextLook == nil, "nothing starts while it sleeps", "\(line.got.dropFirst(count).map(\.title))")
            phone.wake(); await quiet(phone); await settled()
            expect(line.got.dropFirst(count + 1).map(\.title) == (isSlow ? [] : ["Offline"]) + ["Second", "Third"], "but once it is awake", "\(line.got.dropFirst(count).map(\.title))")
            controller.notes.forEach(controller.dismiss)
        }
        // It is about to sleep, stays awake after all without a word, and is about to sleep once more.
        who.isHere = true; phone.wake()
        controller.announce(try ["Cut short", "The next time"].map { try noticed(controller, $0) }); await settled()
        line.holdUp(true); controller.sleep(); line.holdUp(false); await quiet(phone)
        expect(line.got.last?.title == "Cut short", "(one is left)")
        controller.sleep()
        expect(line.got.last?.title == "The next time", "what is left goes when it is about to sleep again")
        await settled(); controller.notes.forEach(controller.dismiss)
        phone.lastMinute = 0.4

        // Awake again
        phone.wakePause = 0.5
        who.isHere = false; who.idle = { 9999 }
        phone.wake(); ring(controller, "Overslept"); await pause(200)
        expect(line.got.last?.title == "The next time" && phone.nextLook != nil, "whoever opens the lid gets a moment to sit down")
        who.isHere = true; who.idle = { 0 }; await pause(700)
        expect(line.got.last?.title == "The next time" && looks(phone, in: 120), "and is not told on the iPhone what can be seen here", "\(line.got.map(\.title))")
        controller.notes.forEach(controller.dismiss)
        who.isHere = false
        phone.wake(); controller.announce([try noticed(controller, "Nobody came")])
        await eventually("if nobody comes, it goes") { line.got.last?.title == "Nobody came" }
        controller.notes.forEach(controller.dismiss)

        // Opened and closed again
        who.isHere = true
        phone.wakePause = 60
        phone.wake(); controller.announce([try noticed(controller, "Only for a moment")]); await settled()
        controller.sleep()
        expect(line.got.last?.title == "Only for a moment", "somebody who closes it again right away has certainly left")
        // After a failure, waking up is a new beginning
        await settled(); controller.notes.forEach(controller.dismiss)
        phone.wakePause = 0.2
        line.answer(.failed("This Mac is offline.", mayHaveArrived: false)); who.isHere = false
        phone.wake(); controller.announce([try noticed(controller, "On the train")])
        await eventually("(no network)") { phone.problem != nil }
        expect(looks(phone, in: 15), "(it waits)")
        phone.wake()
        await eventually("after waking, an old failure doesn’t count", seconds: 3) { phone.problem == nil && line.got.last?.title == "On the train" }
        finish(controller)
        expect(phone.nextLook == nil, "nothing is left running")
    }
}

extension Shots {
    /// The part of Settings about the iPhone, in everything it can look like.
    static func phone(_ controller: Controller, _ line: PretendPhone, _ shoot: (String, NSWindow?) async -> Void) async {
        let phone = controller.phone, model = controller.model
        func settings(_ name: String) async {
            controller.closePanel(); controller.releasePanel()
            (phone.isLookedFor, model.showsSettings) = (true, true)
            controller.showPanel()
            await shoot(name, controller.panel)
        }
        func done() async { while phone.isBusy { await Drive.pause(20) } }
        await settings("phone-new")
        (phone.user, phone.token) = Drive.codes
        phone.copyKey()
        await settings("phone-ready")
        line.answer(.refused("Pushover says: application token is invalid."), .delivered, .failed("This Mac is offline.", mayHaveArrived: false))
        phone.connect(); await done()
        await settings("phone-refused")
        phone.connect(); await done()
        await settings("phone-connected")
        phone.test(); await done()
        await settings("phone-offline")
        controller.closePanel()
        phone.complain("Pushover says: application token is invalid.")
        try? await Task.sleep(for: .seconds(2))
        await shoot("phone-said", controller.bubble)
        controller.notes.forEach(controller.dismiss)
    }
}
