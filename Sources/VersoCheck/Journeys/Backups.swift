import AppKit
@testable import VersoCore
@testable import VersoUI

extension Drive {
    /// Turning backups on, making some, what goes wrong with folders and codes, and bringing one back.
    static func backups() async throws {
        let (controller, hands) = try await open(.ideas)
        defer { finish(controller) }
        let model = controller.model, home = model.store.home, desk = model.backups, files = FileManager.default
        let safe = home.root.deletingLastPathComponent().appending(path: "Safe \(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: safe, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: safe) }
        var restarts = 0, answer: URL? = safe, asked = 0
        model.actions.restart = { restarts += 1 }
        model.picked = { _ in answer }
        model.presentPicker = { _, done in
            asked += 1
            done(answer == nil ? .cancel : .OK)
        }
        model.store.addIdea("Water the plants")
        func names() -> [String] { ((try? files.contentsOfDirectory(atPath: safe.path)) ?? []).sorted() }

        await hands.key(",", code: 43, .command)
        await eventually("⌘, opens settings") { model.showsSettings }
        await pause(250)
        await hands.click("Turn on…", role: "AXButton")
        expect(await hands.sees("Keep this backup code outside this Mac"), "the code comes with what it is for")
        await eventually("and is there in full, without scrolling") { !shown("Backup code: ", hands).isEmpty }
        let text = shown("Backup code: ", hands), code = RecoveryCode(text)
        expect(code != nil, "all of it", "\(text.count) letters")
        await hands.click("Copy code", role: "AXButton")
        expect(model.notebook.board.string(forType: .string).flatMap(RecoveryCode.init) == code && model.notebook.board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true, "it can be copied, and clipboard managers leave it out")

        answer = nil
        await hands.click("I’ve saved it. Choose a folder…", role: "AXButton")
        expect(asked == 1 && !desk.isOn, "no folder, no backup")
        answer = home.root
        await hands.click("I’ve saved it. Choose a folder…", role: "AXButton")
        expect(!desk.isOn && desk.problem?.contains("own folder") == true, "not into Verso’s own folder")
        answer = safe
        await hands.click("I’ve saved it. Choose a folder…", role: "AXButton")
        await eventually("the first backup is made at once") { desk.isOn && !desk.isBusy && names().count == 1 }
        expect(desk.problem == nil && desk.status(model.calendar).hasPrefix("Last one today at"), "and Settings says so", desk.status(model.calendar))
        expect(await hands.sees("How often"), "the choices are there")
        expect(try! !Data(contentsOf: safe.appending(path: names()[0])).contains("Water the plants"), "nobody can read it")

        await hands.click("Characters", role: "AXButton")
        expect(desk.parts.contains(.characters), "characters can come along")
        await hands.click("Characters", role: "AXButton")
        expect(!desk.parts.contains(.characters) && desk.parts.contains(.signIns), "or stay out")

        // Time goes by.
        let day: TimeInterval = 86_400, now = Date.now
        desk.clock = { now.addingTimeInterval(5) }
        desk.runIfDue()
        expect(!desk.isBusy, "once a day is enough")
        desk.often = .weekly
        desk.clock = { now.addingTimeInterval(2 * day) }
        desk.runIfDue()
        expect(!desk.isBusy, "or once a week")
        desk.often = .daily
        await desk.settle()
        expect(names().count == 2, "daily again, and the missed one is made up for", "\(names().count)")
        try files.moveItem(at: safe, to: safe.appendingPathExtension("away"))
        desk.clock = { now.addingTimeInterval(4 * day) }
        desk.runIfDue(); await desk.settle()
        expect(desk.problem?.contains("isn’t there") == true && model.store.problem == nil, "a disk that isn’t connected is only mentioned in Settings")
        desk.clock = { now.addingTimeInterval(11 * day) }
        desk.runIfDue(); await desk.settle()
        expect(model.store.problem?.contains("backup") == true, "after a week it is worth a word")
        model.store.problem = nil
        desk.runIfDue(); await desk.settle()
        expect(model.store.problem == nil, "said once")
        try files.moveItem(at: safe.appendingPathExtension("away"), to: safe)
        desk.runIfDue(); await desk.settle()
        expect(desk.problem == nil && names().count == 3, "and it goes on by itself once the folder is back")
        desk.clock = { .now }

        // Back again, on the Mac that made it.
        let file = safe.appending(path: names()[0])
        model.store.addIdea("Written later")
        answer = file
        let other = safe.appending(path: "Not one.versobackup")
        try Data("something else".utf8).write(to: other)
        desk.open(file); desk.open(other)
        await eventually("only the file chosen last counts") { desk.found == nil && desk.restoreProblem == "That isn’t a backup of Verso." }
        try files.removeItem(at: other)
        desk.open(other)
        await eventually("and one that is gone is called so") { desk.found == nil && desk.restoreProblem?.contains("can’t open") == true }
        await hands.click("Choose…", role: "AXButton")
        await eventually("this Mac knows the code") { desk.found?.manifest?.ideas == 1 }
        await hands.click("Restore and restart", role: "AXButton")
        await eventually("it restarts") { restarts == 1 && Restore.isWaiting(home) }
        expect(model.store.ideas.count == 2, "nothing has changed yet")
        await hands.click("Don’t restore", role: "AXButton")
        await eventually("and can still be called off") { !Restore.isWaiting(home) && !files.fileExists(atPath: home.root.appending(path: "Restoring").path) }

        // On a Mac that has never seen it.
        expect((model.engine.secrets.entry(for: SecretNumber.restored) ?? nil) == nil, "with nothing left in the Keychain")
        await hands.click("Turn off…", role: "AXButton")
        await hands.click("Turn off", role: "AXButton")
        await eventually("backups are off") { !desk.isOn }
        expect(names().count == 3, "and stay where they are")
        // With a password, for whoever would rather remember something.
        await hands.click("Turn on…", role: "AXButton")
        await hands.click("Use a password instead", role: "AXButton")
        expect(await hands.sees("Choose a backup password"), "a password will do as well")
        func fill(_ first: String, _ second: String) async {
            for (field, text) in [("Backup password", first), ("Backup password again", second)] {
                guard let place = hands.things().first(where: { $0.role == "AXTextField" && $0.label == field }) else { expect(false, "there is a field “\(field)”"); return }
                await hands.click(place.frame)
                await hands.command(#selector(NSText.selectAll(_:)))
                await hands.type(text)
            }
        }
        /// The folder window stays open until the test says so.
        var choosing: [(NSApplication.ModalResponse) -> Void] = []
        let usual = model.presentPicker
        model.presentPicker = { _, done in choosing.append(done) }
        await fill("four made up words", "four made up wards")
        await hands.click("Choose a folder…", role: "AXButton")
        expect(choosing.isEmpty, "both have to be the same")
        expect(await hands.sees("The two passwords aren’t the same."), "and it says so")
        await fill("four made up words", "four made up words")
        await hands.click("Choose a folder…", role: "AXButton")
        expect(choosing.count == 1, "then it asks for a folder")
        await fill("other", "four made up words")
        choosing.popLast()?(.OK)
        await pause(900)
        expect(!desk.isOn && !desk.isTurningOn, "a password changed meanwhile doesn’t count")
        await fill("four made up words", "four made up words")
        await hands.click("Choose a folder…", role: "AXButton")
        await hands.click("Cancel", role: "AXButton")
        choosing.popLast()?(.OK)
        await pause(900)
        expect(!desk.isOn && !desk.isTurningOn, "nor one that was cancelled")
        desk.turnOn(password: "", in: safe)
        expect(!desk.isTurningOn, "and none at all never does")
        await hands.click("Turn on…", role: "AXButton")
        await hands.click("I’ve saved it. Choose a folder…", role: "AXButton")
        await hands.click("Cancel", role: "AXButton")
        choosing.popLast()?(.OK)
        await pause(300)
        expect(!desk.isOn, "the same goes for a code")
        model.presentPicker = usual
        await hands.click("Turn on…", role: "AXButton")
        await hands.click("Use a password instead", role: "AXButton")
        await hands.click("Use a code instead", role: "AXButton")
        await eventually("and back") { !shown("Backup code: ", hands).isEmpty }
        await hands.click("Cancel", role: "AXButton")
        let secret = safe.appending(path: "Secret", directoryHint: .isDirectory)
        try files.createDirectory(at: secret, withIntermediateDirectories: true)
        desk.turnOn(password: "four made up words", in: secret)
        await eventually("the backup is made with it") { desk.isOn && !desk.isBusy && ((try? files.contentsOfDirectory(atPath: secret.path)) ?? []).count == 1 }
        expect(desk.status(model.calendar).contains("password"), "Settings says what opens it", desk.status(model.calendar))
        let locked = secret.appending(path: try files.contentsOfDirectory(atPath: secret.path)[0])
        desk.turnOff()
        desk.open(locked)
        await eventually("elsewhere it asks for the password") { !desk.isLooking && desk.found?.takesPassword == true && desk.found?.manifest == nil }
        expect(await hands.sees("Enter your backup password"), "in words")
        desk.typed = "four Made up words"; desk.enter()
        await eventually("another one doesn’t open it") { desk.restoreProblem?.contains("password doesn’t open") == true }
        desk.typed = "four made up words"; desk.enter()
        await eventually("the right one does") { desk.found?.manifest != nil }
        expect(desk.typed.isEmpty, "and isn’t kept any longer")
        desk.cancel()
        try files.removeItem(at: secret)

        await hands.click("Choose…", role: "AXButton")
        await eventually("now it asks for the code") { desk.found != nil && !desk.isLooking && desk.found?.manifest == nil }
        desk.typed = "ABC"; desk.enter()
        expect(desk.restoreProblem?.contains("whole") == true, "half a code won’t do")
        desk.typed = RecoveryCode.new().text; desk.enter()
        await eventually("neither will another one") { desk.restoreProblem?.contains("doesn’t fit") == true }
        desk.typed = text.lowercased(); desk.enter()
        await eventually("the right one does, however it is typed") { desk.found?.manifest != nil && desk.restoreProblem == nil }
        await hands.click("Restore and restart", role: "AXButton")
        await eventually("it restarts again") { restarts == 2 }
        controller.stop()
        model.store.db.close()
        try Restore.finish(home)
        let store = try Store(home: home)
        expect(store.ideas.map(\.body) == ["Water the plants"], "and then everything is as it was")
        // The Keychain is locked at that start, and unlocked a little later.
        let fussy = FussySecrets(), later = BackupDesk(store, fussy)
        var came: [Restore.Outcome] = []
        later.signInsCame = { came.append($0) }
        later.patience = .milliseconds(50)
        if let entry = model.engine.secrets.headers(for: SecretNumber.restored, at: "local.verso.backup") { fussy.set(entry, for: SecretNumber.restored, at: "local.verso.backup") }
        fussy.isLocked = true
        later.run()
        await eventually("while it is locked, that is what Settings says") { later.status(model.calendar).contains("Keychain is locked") }
        expect(Restore.owesSignIns(home) && !later.isBusy, "and no backup is made")
        expect(!later.turnOn(.new(), in: safe) && later.problem?.contains("isn’t complete") == true, "nor a new code, which the restored one would replace")
        fussy.isLocked = false
        await eventually("then it goes on by itself") { came == [.done] && !Restore.owesSignIns(home) }
        await later.settle()
        expect(later.problem == nil, "as if nothing had been", later.status(model.calendar))
        try Restore.prepare(file, key: BackupKey(code!), for: home, secrets: model.engine.secrets)
        store.db.close()
        try Restore.finish(home)
        expect(Restore.bringSignIns(home, to: model.engine.secrets) == .done && (BackupKey.kept(in: model.engine.secrets) ?? nil)?.key == code.map { BackupKey($0) }, "with the code that is on paper")
    }
}
