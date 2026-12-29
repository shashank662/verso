import AppKit
@testable import VersoCore
@testable import VersoUI

/// Things that a review found would go wrong. Every one of these failed before it was mended.
extension Drive {
    // MARK: While typing

    static func mending() async throws {
        // This build must not run maintenance, sync, or editable windows against a newer schema.
        do {
            let fixture = try await makeController(demo: false)
            defer { finish(fixture) }
            fixture.store.db.version = Schema.migrations.count + 1
            do {
                _ = try await makeController(demo: false, at: fixture.store.home)
                expect(false, "a newer database stops launch before maintenance")
            } catch is Controller.NewerDatabase {
                expect(fixture.store.db.version == Schema.migrations.count + 1, "the newer database is left alone")
            }
        }
        let (controller, first) = try await open(.tasks)
        let store = controller.store, model = controller.model
        guard let id = store.addIssue(title: "ABC", project: store.projects[0].id) else { return expect(false, "a task is added") }
        func title() -> String { store.issue(id)?.title ?? "" }
        func edit(_ hands: Hands) async -> NSTextView? {
            guard let field = hands.things().last(where: { ($0.role == "AXTextArea" || $0.role == "AXTextField") && $0.value.hasPrefix("ABC") }) else { return nil }
            await hands.click(field.frame)
            guard let text = hands.window.firstResponder as? NSTextView else { return nil }
            text.moveToEndOfDocument(nil)
            return text
        }
        model.openIssue = id
        await pause(500)
        if let text = await edit(first) {
            await first.type("D")
            text.deleteBackward(nil)
            await pause(900)
            model.flush()
            expect(title() == "ABC", "a letter that was typed and taken back is never saved", title())
        } else { expect(false, "the title can be edited") }

        if await edit(first) != nil {
            await first.type("E")
            model.delete(.issue(id), name: "ME-1")
            model.undo()
            expect(title() == "ABCE", "what was typed right before deleting comes back with Undo", title())
        }
        model.openIssue = nil
        await pause(300)

        // Text that has not been added yet
        model.openIssue = id
        await pause(500)
        await first.click("Write a note…")
        await first.type("half a thought")
        controller.closePanel(); controller.releasePanel()
        controller.showPanel(.tasks)
        await pause(500)
        if let panel = controller.panel { expect(await Hands(window: panel).sees("half a thought"), "a half-written note is still there after the panel was let go") }
        model.openIssue = nil

        // An idea in the middle of being edited
        guard let idea = store.addIdea("Old words"), let panel = controller.panel else { return expect(false, "an idea is added") }
        let hands = Hands(window: panel)
        model.show(.ideas)
        await pause(400)
        await hands.click("Old words", role: "AXStaticText")
        if await hands.ready(with: "Old words") {
            await hands.key("a", code: 0, .command)
            await hands.type("New words")
            controller.closePanel()
            expect(store.ideas.first { $0.id == idea }?.body == "New words", "closing the panel keeps an edit", store.ideas.first { $0.id == idea }?.body ?? "")
        } else { expect(false, "an idea can be edited") }

        // Escape and what is not on screen
        controller.showPanel(.watch)
        var draft = WatchDraft(kind: .price)
        model.edit(draft)
        draft.target = "AAPL"
        model.editingWatch = draft
        model.show(.reminders)
        await pause(300)
        if let panel = controller.panel { await Hands(window: panel).escape() }
        await pause(150)
        expect(model.editingWatch?.target == "AAPL", "Escape leaves a watch alone that is being filled in on another tab")
        controller.showPanel(.watch)
        await pause(300)
        if let panel = controller.panel { await Hands(window: panel).escape() }
        await pause(150)
        expect(model.editingWatch == nil && model.toast?.undo != nil, "on its own tab it closes it, with a way back")
        model.undo()
        expect(model.editingWatch?.target == "AAPL", "and everything is still filled in")
        finish(controller)
    }

    // MARK: Without anybody typing

    static func slips() async throws {
        try await repeatedFailures()
        try await watchKeychain()
        let secrets = FussySecrets()
        let controller = try await makeController(demo: false, secrets: secrets)
        let store = controller.store, model = controller.model, notifier = controller.notifier as! FakeNotifier, calendar = store.calendar
        controller.start()
        await pause(100)

        // Nothing that could not be saved is thrown away or celebrated
        let kept = store.addIdea("Keep me")
        try store.db.run("PRAGMA query_only = 1")
        expect(!model.addIdea("lost?") && store.problem != nil, "a full disk is reported, and the words stay where they were typed")
        if let idea = store.ideas.first(where: { $0.id == kept }) { model.finish(idea) }
        expect(store.ideas.contains { $0.id == kept } && model.toast == nil, "nothing claims to be done when it could not be saved")
        try store.db.run("PRAGMA query_only = 0")
        // An edit that could not be saved waits until it can
        let edited = store.addIssue(title: "Before", project: store.projects[0].id) ?? 0
        try store.db.run("PRAGMA query_only = 1")
        model.unsaved["issue-title-\(edited)"] = .init(text: "After") { if var issue = store.issue(edited) { issue.title = "After"; return store.updateIssue(issue) } else { return true } }
        model.flush(); model.show(.ideas)
        expect(store.issue(edited)?.title == "Before" && model.unsaved.count == 1, "an edit that could not be saved is not forgotten")
        try store.db.run("PRAGMA query_only = 0")
        model.flush()
        expect(store.issue(edited)?.title == "After" && model.unsaved.isEmpty, "and saved as soon as that works")
        store.delete(.issue(edited))
        expect(model.addIdea("#groceries") && store.ideas.contains { $0.body.contains("groceries") }, "an old problem does not get in the way, and a label alone is an idea too")
        store.problem = nil

        // Tokens
        var draft = WatchDraft(kind: .site)
        (draft.target, draft.headerText) = ("https://old.example", "Authorization: Bearer one")
        await model.save(draft)
        guard let watch = store.watches.first else { return expect(false, "a watch is added") }
        expect(!watch.paused && secrets.headers(for: watch.id, at: watch.source.address ?? "") == ["Authorization": "Bearer one"], "a watch with a token starts once the token is stored")
        secrets.refuses = true
        var moved = WatchDraft(watch, headers: secrets.headers(for: watch.id, at: watch.source.address ?? "") ?? [:])
        moved.target = "https://new.example"; moved.addressChanged()
        expect(moved.headerText.isEmpty, "the old token is taken out for a new address")
        moved.headerText = "Authorization: Bearer two"
        model.edit(moved)
        await model.save(moved)
        expect(store.watches.first?.source == watch.source && model.editingWatch == moved, "if the Keychain says no, the old token never goes to the new address")
        draft.target = "https://another.example"
        model.edit(draft); await model.save(draft)
        expect(store.watches.count == 1, "nor is a new watch started without its token")
        secrets.refuses = false
        // The other way round: the token could be saved, the address could not
        try store.db.run("PRAGMA query_only = 1")
        model.edit(moved); await model.save(moved)
        expect(model.editingWatch == moved && store.watches.first?.source == watch.source && secrets.headers(for: watch.id, at: watch.source.address ?? "") == ["Authorization": "Bearer one"], "if only the address can’t be saved, the old token stays with the old one")
        expect(secrets.headers(for: watch.id, at: "https://new.example") == [:], "and the new one is not left lying around")
        try store.db.run("PRAGMA query_only = 0")
        await model.save(moved)
        expect(model.editingWatch == nil && store.watches.first.map { secrets.headers(for: $0.id, at: $0.source.address ?? "") == ["Authorization": "Bearer two"] } ?? false, "once it works, both change")
        // A number that was used before, as after going back to a backup
        for number in watch.id + 1...watch.id + 9 { secrets.set(["Authorization": "Bearer stale"], for: number, at: "https://plain.example") }
        var plain = WatchDraft(kind: .site); plain.target = "https://plain.example"
        await model.save(plain)
        expect(store.watches.last.map { $0.id > watch.id && secrets.headers(for: $0.id, at: $0.source.address ?? "") == [:] } ?? false, "a new watch never takes over an old token", "\(store.watches.map(\.id))")
        // Deleting one that can't be deleted leaves everything as it was
        if let first = store.watches.first {
            try store.db.run("PRAGMA query_only = 1")
            model.delete(first)
            expect(store.watches.contains { $0.id == first.id } && secrets.headers(for: first.id, at: first.source.address ?? "") == ["Authorization": "Bearer two"], "a watch that could not be deleted keeps its token")
            try store.db.run("PRAGMA query_only = 0")
            model.delete(first)
            expect(secrets.headers(for: first.id, at: "https://new.example") == ["Authorization": "Bearer two"], "the token stays until Undo goes away")
            model.undo()
            expect(store.watches.first(where: { $0.id == first.id }).map { secrets.headers(for: $0.id, at: $0.source.address ?? "") == ["Authorization": "Bearer two"] && !$0.paused } ?? false, "and Undo brings both back")
        }
        secrets.isLocked = true
        store.problem = nil
        if let own = store.watches.first(where: \.hasHeaders) {
            await model.edit(own)
            expect(model.editingWatch == nil && store.problem != nil, "with a locked Keychain the editor doesn’t open as if there were no token")
            store.problem = nil
            model.delete(own)
            expect(!store.watches.contains { $0.id == own.id } && store.problem == nil, "deleting a watch needs no Keychain")
            model.undo()
            expect(store.watches.contains { $0.id == own.id && !$0.paused }, "neither does Undo")
        }
        store.problem = nil
        if let plain = store.watches.first(where: { !$0.hasHeaders }) {
            await model.edit(plain)
            expect(model.editingWatch != nil && store.problem == nil, "one without a token has nothing to do with it")
            var renamed = WatchDraft(plain, headers: [:]); renamed.name = "Plain and simple"
            expect(await model.save(renamed) && store.watches.contains { $0.name == "Plain and simple" }, "and can be changed")
        }
        secrets.isLocked = false
        // GitLab's new token can't be saved
        let server = "https://git.example"
        expect(await model.watch(.gitlab, server: server, token: "glpat-one"), "GitLab is watched")
        secrets.refuses = true
        store.problem = nil
        expect(!(await model.watch(.gitlab, server: server, token: "glpat-two")) && store.problem != nil, "a token that could not be saved is not called connected")
        secrets.refuses = false
        if let gitlab = store.watches.last {
            expect(secrets.headers(for: gitlab.id, at: gitlab.source.address ?? "") == ["PRIVATE-TOKEN": "glpat-one"] && gitlab.headerVersion == 1, "and the old one stays")
            var renamed = WatchDraft(gitlab, headers: ["PRIVATE-TOKEN": "glpat-one"]); renamed.name = "Ours"
            secrets.refuses = true
            expect(await model.save(renamed) && store.watches.last?.name == "Ours" && store.watches.last?.headerVersion == 1, "a new name alone leaves the token alone")
            secrets.refuses = false
            // Lost, as with a new login Keychain
            secrets.set([:], for: gitlab.id, at: server)
            await model.edit(gitlab)
            expect(model.editingWatch?.whereItWent?.contains("missing") == true && model.editingWatch?.missing == "Enter a token for this server", "a lost token is asked for again", model.editingWatch?.whereItWent ?? "nothing")
            model.editingWatch = nil
            model.delete(gitlab)
            expect(!store.watches.contains { $0.id == gitlab.id }, "and does not keep the watch from being deleted")
        }
        model.editingWatch = nil
        store.problem = nil

        // Undo takes back one thing only
        let later = Due(Date.now.addingTimeInterval(7200), hasTime: true, calendar: calendar)
        guard let bread = store.addReminder(title: "Bread", due: later), let reminder = store.reminders.first(where: { $0.id == bread }) else { return expect(false, "a reminder is added") }
        model.snooze(reminder, .hour)
        if var edited = store.reminders.first(where: { $0.id == bread }) { edited.title = "Sourdough"; store.updateReminder(edited) }
        model.undo()
        expect(store.reminders.first { $0.id == bread }.map { $0.title == "Sourdough" && $0.snoozedUntil == nil } ?? false, "undoing a snooze leaves later edits alone")

        // A daily one, ticked off in the panel while its notification is still on screen
        let earlier = Date.now.addingTimeInterval(-600), today = Due(earlier, hasTime: true, calendar: calendar)
        if let daily = store.addReminder(title: "Pills", due: today, repeats: .daily), let pills = store.reminders.first(where: { $0.id == daily }) {
            notifier.shown = [(daily, today.text)]
            model.finish(pills)
            let next = store.reminders.first { $0.id == daily }?.due
            expect(next != today && notifier.shown.isEmpty, "ticking it off also takes its notification away")
            controller.respond(to: .finishReminder(daily, rang: today.text))
            controller.respond(to: .snoozeReminder(daily, rang: today.text, minutes: 10))
            model.finish(pills)
            expect(store.reminders.first { $0.id == daily }.map { $0.due == next && $0.snoozedUntil == nil } ?? false && store.history(kind: .reminder).count == 1, "an old button never ticks off tomorrow as well")
        }

        if let id = store.addReminder(title: "No date", due: today), var old = store.reminders.first(where: { $0.id == id }) {
            notifier.shown = [(id, today.text)]
            old.due = nil
            store.updateReminder(old)
            expect(notifier.shown.isEmpty && controller.isOver(id, today.text), "taking away the date clears the old notification")
            controller.respond(to: .finishReminder(id, rang: today.text))
            expect(store.reminders.contains { $0.id == id }, "an old button cannot tick it off")
            old.snoozedUntil = earlier
            expect(old.isAbout(today.text, calendar: calendar), "a snooze can still ring without a date")
        }

        // Editing a task has nothing to do with notifications
        let plans = notifier.plans
        if let task = store.addIssue(title: "Some task", project: store.projects[0].id) {
            for i in 0..<5 { if var issue = store.issue(task) { issue.title = "Some task \(i)"; store.updateIssue(issue) }; await pause(30) }
        }
        await pause(150)
        expect(notifier.plans == plans, "editing a task does not book every notification again", "\(notifier.plans - plans) times")

        // Something waits while quick capture is open
        controller.showCapture()
        controller.say(SpeechNote(title: "While you type"))
        expect(controller.bubble?.isVisible != true, "nothing covers quick capture")
        controller.toggleCapture()
        expect(controller.bubble?.isVisible == true, "what was waiting shows once it closes")
        controller.notes.forEach(controller.dismiss)

        // macOS says no after all
        notifier.refuses = true
        controller.announce([store.happen("Down", .warning)])
        expect(controller.notes.contains { $0.title == "Down" }, "an alert that macOS turns down is said by the icon")
        controller.notes.forEach(controller.dismiss)
        notifier.refuses = false
        notifier.limit = 60
        let crowd = Date.now.addingTimeInterval(40 * 86400)
        for i in 1...61 { store.addReminder(title: "Crowd \(i)", due: Due(crowd, hasTime: true, calendar: calendar)) }
        controller.prefs.wrapsUp = false
        controller.lookAtClock(now: crowd.addingTimeInterval(61))
        expect(controller.notes.count(where: { $0.title.hasPrefix("Crowd") }) + controller.notes.flatMap(\.reminders).count(where: { $0.title.hasPrefix("Crowd") }) >= 1, "what is over the limit of macOS is said by the icon", "\(controller.notes.map(\.title))")
        for reminder in store.reminders where reminder.title.hasPrefix("Crowd") { store.delete(.reminder(reminder.id)) }
        controller.notes.forEach(controller.dismiss)

        // Put off to a time before it was due
        if let early = store.addReminder(title: "Noon", due: Due(Date.now.addingTimeInterval(7200), hasTime: true, calendar: calendar)) {
            let rang = Date.now.addingTimeInterval(-60)
            store.snooze(early, until: rang)
            controller.respond(to: .finishReminder(early, rang: Due(rang, hasTime: true, calendar: calendar).text))
            expect(!store.reminders.contains { $0.id == early }, "Done works on one that was snoozed ahead of time")
        }
        let ahead = Reminder(id: 1, title: "", due: Due(Date.now.addingTimeInterval(86400 * 2), hasTime: true, calendar: calendar))
        expect(Snooze.choices(for: ahead, now: .now, calendar: calendar).isEmpty, "and nothing is put off to an earlier time")

        // A restart can fall between ticking a note off and hearing its words.
        if let done = store.addVoice(file: "finished.m4a", duration: 1, peaks: []),
           let deleted = store.addVoice(file: "deleted.m4a", duration: 1, peaks: []) {
            store.finishIdea(done)
            store.delete(.idea(deleted))
            let back = try await makeController(demo: false, at: store.home)
            back.prefs.transcribes = true
            var heard: [String] = []
            back.voice.read = { file, _ in heard.append(file.lastPathComponent); return "Restored words" }
            await back.voice.pickUp()
            await back.voice.pickUp()
            expect(heard == ["finished.m4a"], "a finished note is heard once and a deleted one stays quiet")
            expect(back.store.history(kind: .idea).contains { $0.itemID == done && $0.title == "Restored words" }, "the words show up in Done")
            back.store.unfinishIdea(done)
            expect(back.store.ideas.contains { $0.id == done && $0.body == "Restored words" }, "they come back with the note too")
            back.stop()
        }

        // Typed words are worth more than heard ones
        if let voice = store.addVoice(file: "none.m4a", duration: 1, peaks: []) {
            controller.voice.read = { _, _ in "heard" }
            await controller.voice.pickUp()
            expect(store.ideas.first { $0.id == voice }?.transcript == Idea.Transcript.none, "automatic transcription stays off")
            await controller.voice.transcribe(voice)
            expect(store.ideas.first { $0.id == voice }?.body == "heard", "Turn into text works even when automatic transcription is off")
            store.editIdea(voice, body: "typed")
            store.finishIdea(voice)
            store.setTranscript(voice, .done, text: "heard")
            store.unfinishIdea(voice)
            expect(store.ideas.first { $0.id == voice }?.body == "typed", "a late transcript never replaces what was typed, even in a finished idea")
        }
        finish(controller)

        // The question at the end of the day
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
        expect(!WrapUp.isTime(now: at(24, 0, 5), minutes: 1430, handled: "2026-12-23", snoozedUntil: at(24, 0, 5), calendar: calendar), "a late snooze ends at midnight")
        expect(WrapUp.isTime(now: at(24, 19), minutes: 1140, handled: "2026-12-23", snoozedUntil: at(23, 19, 20), calendar: calendar), "a snooze from yesterday does not silence today")
        expect(!WrapUp.isTime(now: at(23, 19, 10), minutes: 1140, handled: "2026-12-23", snoozedUntil: at(23, 19, 20), calendar: calendar), "today’s is waited for")
        expect(WrapUp.isTime(now: at(23, 19, 25), minutes: 1140, handled: "2026-12-23", snoozedUntil: at(23, 19, 20), calendar: calendar), "and then asks again, even if the Mac was locked at that very moment")
        expect(WrapUp.next(after: at(23, 19, 21), minutes: 1140, handled: "2026-12-23", snoozedUntil: at(23, 19, 20), calendar: calendar) == at(23, 19, 24), "it looks again every few minutes until somebody is there")
        expect(!WrapUp.isTime(now: at(23, 21), minutes: 1140, handled: "2026-12-23", snoozedUntil: at(23, 19, 20), calendar: calendar), "but not for the whole evening")
    }

    /// With notifications refused, or never asked for.
    static func unheard() async throws {
        // Never asked: the very first thing comes from a script
        do {
            let controller = try await makeController(demo: false), notifier = controller.notifier as! FakeNotifier, store = controller.store
            notifier.allowed = nil
            notifier.waits = true
            controller.start()
            await pause(150)
            expect(notifier.asked == 0, "nobody is asked before there is a reason")
            let soon = Due(Date.now.addingTimeInterval(3600), hasTime: true, calendar: store.calendar)
            store.addReminder(title: "From a script", due: soon)
            await eventually("the first reminder is the reason") { notifier.asked == 1 }
            controller.announce([store.happen("Meanwhile")])
            expect(controller.notes.contains { $0.title == "Meanwhile" }, "until there is an answer, the icon says it")
            expect(controller.model.canNotify, "and nobody is told that notifications are off")
            notifier.waits = false
            await eventually("after a yes, macOS gets the plan") { notifier.planned.contains { $0.title == "From a script" } }
            store.addReminder(title: "Another", due: soon)
            await pause(100)
            expect(notifier.asked == 1, "it asks once")
            finish(controller)
        }

        // Refused
        let controller = try await makeController(demo: false), notifier = controller.notifier as! FakeNotifier, store = controller.store, calendar = store.calendar
        notifier.allowed = false
        controller.prefs.wrapsUp = false    // it would join in, depending on the time of day
        controller.start()
        await pause(150)
        let yesterday = Due(Date.now.addingTimeInterval(-86400 + 3600), hasTime: true, calendar: calendar)
        if let id = store.addReminder(title: "Every day", due: yesterday, repeats: .daily), let reminder = store.reminders.first(where: { $0.id == id }) {
            let rings = ReminderPlan.rings(for: [reminder], now: .now, calendar: calendar).map(\.date)
            for (day, ring) in rings.prefix(3).enumerated() {
                controller.lookAtClock(now: ring.addingTimeInterval(1))
                expect(controller.notes.count(where: { $0.title == "Every day" }) == 1, "a daily reminder rings again, even if the last one was never ticked off", "day \(day)")
                controller.notes.forEach(controller.dismiss)
            }
            store.delete(.reminder(id))
        }
        let when = Date.now.addingTimeInterval(20 * 86400)
        for i in 1...7 { store.addReminder(title: "Number \(i)", due: Due(when, hasTime: true, calendar: calendar)) }
        controller.lookAtClock(now: when.addingTimeInterval(61))
        expect(controller.notes.count == 1 && controller.notes[0].title == "7 reminders are due" && (1...5).allSatisfy { controller.notes[0].text.contains("Number \($0)") } && controller.notes[0].text.hasSuffix("and 2 more"), "seven at once are all accounted for", "\(controller.notes.map(\.title))")
        for reminder in store.reminders.filter({ $0.title.hasPrefix("Number") }).prefix(6) { store.completeReminder(reminder.id) }
        expect(controller.notes.count == 1 && controller.notes[0].title == "Number 7", "the bubble keeps up while they are ticked off elsewhere", "\(controller.notes.map(\.title))")
        store.reminders.filter { $0.title.hasPrefix("Number") }.forEach { store.completeReminder($0.id) }
        expect(controller.notes.isEmpty, "and goes with the last one")

        // A bubble about something that was dealt with elsewhere
        let soon = Date.now.addingTimeInterval(30 * 86400)
        if let id = store.addReminder(title: "Call back", due: Due(soon, hasTime: true, calendar: calendar)) {
            controller.lookAtClock(now: soon.addingTimeInterval(1))
            expect(controller.notes.contains { $0.title == "Call back" }, "(it rings)")
            store.completeReminder(id)
            expect(controller.notes.isEmpty && controller.bubble?.isVisible != true, "a bubble goes when its reminder is ticked off somewhere else")
        }
        finish(controller)
    }

    // MARK: Animations

    static func acts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "verso-acts-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // An idle loop, and a move with a long blade that makes its picture twice as wide. Drawn at another size, too.
        let calm = try Sheets.save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 1200, height: 800)), folder.appending(path: "idle.png"))
        let wide = try Sheets.save(Sheets.draw(4, 2, count: 7, size: CGSize(width: 1600, height: 700), lines: true, tall: 0.55, blade: true), folder.appending(path: "strike.png"))
        guard let idleFile = try SpriteSheet.convert(calm, into: folder, pose: .idle), let strikeFile = try SpriteSheet.convert(wide, into: folder, pose: .strike) else { return expect(false, "both sheets are recognised") }
        for size in [44.0, 76, 160] {
            let idle = IconView(size: size)
            idle.show(try IconLoader.load(idleFile, size: size, scale: 2, background: .keep))
            let act = try Act.load(strikeFile, size: size, scale: 2, takingOverFrom: idle.stance)
            guard let own = Stance(of: act.frames) else { expect(false, "the figure is found"); continue }
            let off = (own.height - idle.stance.height, act.frame.minY + own.bottom - idle.stance.bottom, act.frame.minX + own.middle - idle.stance.middle)
            expect(max(abs(off.0), abs(off.1), abs(off.2)) < size * 0.03, "the figure keeps its size and its place", "at \(size): \(off)")
            expect(act.frame.width > act.frame.height * 0.9, "while the blade has room to swing", "\(act.frame.size)")
        }

        let controller = try await makeController(demo: false)
        controller.start()
        let store = controller.store, model = controller.model, icon = controller.iconWindow
        controller.wardrobe.useIcon(calm)
        controller.wardrobe.usePose(.strike, wide)
        controller.wardrobe.usePose(.done, wide)
        await eventually("sheets can be used as they come") { model.prefs.iconFile != nil && model.prefs.poses.count == 2 }
        await eventually("a new one is shown right away") { icon.isPerforming }
        if let stage = icon.stage { expect(stage.ignoresMouseEvents && !stage.canBecomeKey && stage.parent === icon, "it lets clicks through to the icon and moves along with it") }
        // Both are tried on, one after the other.
        await pause(700)
        await eventually("then everything is back to normal") { !icon.isPerforming && !icon.icon.isAway }

        // See-through while nobody points at it
        model.prefs.iconOpacity = 0.4
        await eventually("the icon can be see-through") { abs(icon.icon.currentOpacity - 0.4) < 0.01 }
        icon.icon.point(at: true)
        expect(icon.icon.currentOpacity == 1, "and is solid while somebody points at it")
        icon.icon.point(at: false)
        controller.wardrobe.perform([.strike], else: nil)
        await eventually("(performing)") { icon.isPerforming }
        expect(icon.playing?.frames.scale == 2, "a move keeps Retina detail across displays")
        expect(abs((icon.stage?.opacity ?? 0) - 0.4) < 0.01, "an animation is just as see-through", "\(icon.stage?.opacity ?? -1)")
        icon.icon.point(at: true)
        expect(icon.stage?.opacity == 1, "and follows the pointer too")
        icon.icon.point(at: false)
        icon.endPerformance()
        model.prefs.flush()
        expect(Preferences(store: store).iconOpacity == 0.4, "that is remembered")
        store.set("icon.opacity", "nonsense"); expect(Preferences(store: store).iconOpacity == 1, "and nonsense is not")
        store.set("icon.opacity", "0"); expect(Preferences(store: store).iconOpacity == 0.2, "it can never disappear completely")
        model.prefs.iconOpacity = 1

        model.addIssue(QuickParse().issue("Quiet task !low"))
        await pause(400)
        expect(!icon.isPerforming, "an ordinary task gets a small hop")
        model.addIssue(QuickParse().issue("Release the app !urgent"))
        await eventually("a big one gets its move") { icon.isPerforming }
        await eventually("once") { !icon.isPerforming }
        if let task = store.issues.first(where: { $0.priority == .urgent }) { model.finish(task) }
        await eventually("without one of its own, a big task that is done falls back to “Ticked off”") { icon.isPerforming }
        icon.orderOut(nil)
        expect(!icon.isPerforming && icon.stage == nil, "hiding the icon ends it")
        icon.orderFrontRegardless()

        model.prefs.poses["listening"] = model.prefs.poses["strike"]
        model.voice.state = .recording(since: .now)
        model.voice.onChange(true)
        func pulses() -> Bool { icon.icon.layer?.sublayers?.contains { $0.animation(forKey: "pulse") != nil } == true }
        await eventually("he listens throughout a recording") { icon.isPerforming && pulses() }
        model.prefs.motion = .never
        await pause()
        expect(!icon.isPerforming && !pulses() && model.voice.isRecording, "Never stops the act and the pulse without stopping the recording")
        model.prefs.motion = .always
        await eventually("listening resumes") { icon.isPerforming && pulses() }
        let moving = icon.stage
        Motion.reducedForTests = true
        controller.displayOptionsChanged()
        await eventually("Reduce Motion replaces listening with a still and a steady ring", seconds: 2) { icon.isPerforming && icon.stage !== moving && !pulses() }
        Motion.reducedForTests = nil
        controller.displayOptionsChanged()
        await eventually("the ring moves again") { pulses() }
        model.voice.cancel()
        model.prefs.poses["listening"] = nil

        // Nobody around
        defer { MotionPolicy.lowPowerForTests = nil }
        controller.idleTime = { 400 }
        controller.wardrobe.usePose(.doze, calm)
        await eventually("he nods off when nobody has touched the Mac for a while") { icon.isPerforming }
        await pause(300)
        MotionPolicy.lowPowerForTests = true
        controller.powerChanged()
        expect(!icon.isPerforming && !icon.icon.mayHop, "Low Power Mode wakes him and stops hops")
        controller.wardrobe.perform([.strike], else: .happy)
        await pause(300)
        expect(!icon.isPerforming, "a new move waits for power")
        MotionPolicy.lowPowerForTests = false
        controller.powerChanged()
        await eventually("the doze can start again") { icon.isPerforming }
        controller.idleTime = { 0 }
        await eventually("and is awake as soon as somebody is back", seconds: 5) { !icon.isPerforming && !icon.icon.isAway }
        controller.idleTime = { 400 }
        controller.wardrobe.usePose(.doze, nil)
        await pause(200)
        expect(!icon.isPerforming, "without an animation for it he just stands there")
        controller.idleTime = { 0 }

        // Order of preference
        expect(Pose.candidates(adding: .bug, .urgent) == [.strike, .bug, .task] && Pose.candidates(adding: .story, .low) == [.story, .task] && Pose.candidates(adding: .task, .medium) == [.task], "new tasks: size, then type")
        expect(Pose.candidates(finishing: .bug, .high, clearsDay: true) == [.cleared, .finisher, .squash, .done] && Pose.candidates(finishing: .task, .low, clearsDay: false) == [.done], "finished ones: the day, size, type")
        expect(Set(Pose.set + [.idle]) == Set(Pose.allCases) && Pose.set.count == Pose.allCases.count - 1, "the big prompt covers every occasion once")
        expect(Pose.everyday.count + Pose.moves.count + Pose.alerts.count + Pose.watches.count + Pose.festive.count + 1 == Pose.allCases.count && Set(Festival.allCases.map(\.pose)) == Set(Pose.festive), "and Settings has a slot for each")
        expect(Pose.allCases.allSatisfy { $0.beats.isEmpty || ($0.beats.count == 7 && $0.beats.allSatisfy { (0.05...1).contains($0) }) }, "every move has a time for each frame")

        // Taking them away again
        let files = { (try? FileManager.default.contentsOfDirectory(atPath: store.home.icon.path)) ?? [] }
        expect(files().count == 3, "one file each", "\(files())")
        controller.wardrobe.usePose(.strike, nil); controller.wardrobe.usePose(.done, nil); controller.wardrobe.useIcon(nil)
        expect(files().isEmpty && model.prefs.poses.isEmpty, "nothing is left behind", "\(files())")
        finish(controller)
    }
    private static func repeatedFailures() async throws {
        let controller = try await makeController(demo: false), store = controller.store
        controller.prefs.wrapsUp = false
        controller.start()
        await controller.backup?.value
        try store.db.run("PRAGMA query_only = 1")
        for attempt in 1...2 {
            expect(!controller.model.addIdea("Another one"), "save \(attempt) is refused")
            await eventually("each failure is said") { controller.notes.first?.title == "That didn’t work" }
            controller.notes.forEach(controller.dismiss)
        }
        controller.iconWindow.icon.onText("A dropped idea")
        await eventually("also when something is dropped on him") { controller.notes.first?.title == "That didn’t work" }
        let first = controller.notes.first
        for _ in 0..<3 { _ = store.addIdea("Same failure"); await pause(60) }
        expect(controller.notes.count == 1 && controller.notes.first == first, "one continuing failure doesn’t keep replacing its own bubble")
        try store.db.run("PRAGMA query_only = 0")
        controller.dismissAll()
        controller.prefs.usesBubble = true
        guard let id = store.addReminder(title: "Call back") else { return expect(false, "added a reminder") }
        store.snooze(id, until: .now.addingTimeInterval(1))
        await eventually("the reminder rings") { controller.notes.first?.title == "Call back" }
        guard let done = controller.notes.first?.choices.first, let item = controller.model.openToday(at: .now).first else { return expect(false, "there is a tick and a Done button") }
        try store.db.run("PRAGMA query_only = 1")
        done.press {}
        await eventually("the failure is said") { controller.notes.first?.title == "That didn’t work" }
        await eventually("it leaves by itself", seconds: 15) { controller.notes.first?.title == "Call back" }
        done.press {}
        await eventually("a second press of Done gets an answer") { controller.notes.first?.title == "That didn’t work" }
        let second = controller.notes.first
        controller.model.finish(item)
        await eventually("a tick in the evening list gets an answer too") { controller.notes.first?.title == "That didn’t work" && controller.notes.first != second }
        try store.db.run("PRAGMA query_only = 0")
        finish(controller)
    }

}

/// Made-up sprite sheets, the way image generators really make them.
enum Sheets {
    /// A round head on a body with one arm, so there is a gap for the backdrop to show through.
    static func figure(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ h: CGFloat, arm: CGFloat) {
        c.setFillColor(CGColor(srgbRed: 0.35, green: 0.2, blue: 0.55, alpha: 1)); c.fill(CGRect(x: x - h * 0.13, y: y, width: h * 0.26, height: h * 0.55))
        c.setFillColor(CGColor(srgbRed: 0.95, green: 0.8, blue: 0.65, alpha: 1)); c.fillEllipse(in: CGRect(x: x - h * 0.22, y: y + h * 0.5, width: h * 0.44, height: h * 0.5))
        c.setStrokeColor(CGColor(srgbRed: 0.2, green: 0.1, blue: 0.3, alpha: 1)); c.setLineWidth(h * 0.05)
        c.move(to: CGPoint(x: x + h * 0.1, y: y + h * 0.45)); c.addLine(to: CGPoint(x: x + h * 0.3, y: y + h * (0.3 + arm))); c.strokePath()
    }

    /// `lines` draws the grid that was not asked for, `stamp` a generator's mark in the last cell, `blade` a long sword in the middle frames.
    static func draw(_ columns: Int, _ rows: Int, count: Int, size: CGSize, backdrop: CGColor = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), stamp: Bool = false,
                     lines: Bool = false, border: Bool = false, tall: CGFloat = 0.7, blade: Bool = false, resting: Bool = false, move: (Int) -> CGPoint = { _ in .zero }) -> CGImage {
        let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(backdrop); c.fill(CGRect(origin: .zero, size: size))
        let w = size.width / CGFloat(columns), h = size.height / CGFloat(rows)
        for i in 0..<count {
            let m = move(i), x = (CGFloat(i % columns) + 0.5) * w + m.x, y = size.height - CGFloat(i / columns + 1) * h + h * 0.08 + m.y
            figure(c, x, y, h * tall, arm: resting ? 0.15 : CGFloat(i % 4) * 0.08)
            // For a blink only the eyes change. A swinging arm would cross the chest we measure.
            if resting {
                let high = h * tall, lid = i == 5 || i == 10 ? 0.04 : i == 6 || i == 8 ? 0.01 : 0.08
                c.setFillColor(CGColor(gray: 0.1, alpha: 1))
                for dx in [-0.12, 0.06] { c.fill(CGRect(x: x + dx * high, y: y + 0.69 * high, width: 0.06 * high, height: lid * high)) }
            }
            if blade, (2...4).contains(i) {
                c.setStrokeColor(CGColor(gray: 0.8, alpha: 1)); c.setLineWidth(h * 0.03)
                c.move(to: CGPoint(x: x - w * 0.42, y: y + h * 0.3)); c.addLine(to: CGPoint(x: x + w * 0.42, y: y + h * 0.4)); c.strokePath()
            }
        }
        if stamp { c.setFillColor(CGColor(gray: 0.85, alpha: 0.8)); c.fillEllipse(in: CGRect(x: size.width - w * 0.35, y: h * 0.3, width: w * 0.16, height: w * 0.16)) }
        c.setStrokeColor(CGColor(gray: 0, alpha: 1)); c.setLineWidth(2)
        if lines {
            for column in 1..<max(columns, 1) { c.move(to: CGPoint(x: CGFloat(column) * w, y: 0)); c.addLine(to: CGPoint(x: CGFloat(column) * w, y: size.height)) }
            for row in 1..<max(rows, 1) { c.move(to: CGPoint(x: 0, y: CGFloat(row) * h)); c.addLine(to: CGPoint(x: size.width, y: CGFloat(row) * h)) }
            c.strokePath()
        }
        if border { c.setLineWidth(6); c.stroke(CGRect(origin: .zero, size: size)) }
        return c.makeImage()!
    }

    static func save(_ image: CGImage, _ url: URL) throws -> URL {
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    static func frames(_ url: URL) -> [CGImage] { CGImageSourceCreateWithURL(url as CFURL, nil).map { source in (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) } } ?? [] }
}
