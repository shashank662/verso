import Foundation
import Observation
import VersoCore

/// Backs everything up into a folder of somebody’s choice, and brings it back.
@MainActor @Observable final class BackupDesk {
    private struct Choice: Codable {
        var often: String, folder: String, parts: Backup.Parts, since: Date
        var last: Date?, size: Int?, leftOut: [String]?, mentioned: Date?, hasPassword: Bool?
    }
    /// Somebody has chosen a file and is on the way to bringing it back.
    struct Found {
        var file: URL
        var key: BackupKey?
        var takesPassword = false
        var manifest: Backup.Manifest?
    }
    private static let setting = "backup"
    static let usualParts: Backup.Parts = [.copies, .recordings, .signIns]

    private let store: Store, secrets: any Secrets
    @ObservationIgnored var clock: () -> Date = { .now }
    @ObservationIgnored private var work: Task<Void, Never>?
    /// After something that isn’t going to be better in five minutes.
    @ObservationIgnored private var rests = Date.distantPast
    private var choice: Choice? { didSet { if let choice, let data = try? JSONEncoder().encode(choice) { store.set(Self.setting, String(decoding: data, as: UTF8.self)) } else { store.set(Self.setting, nil) } } }
    private(set) var isBusy = false
    /// Why the last attempt failed.
    private(set) var problem: String?
    private(set) var isTurningOn = false

    private(set) var found: Found?
    private(set) var isLooking = false
    @ObservationIgnored private var looks = 0
    @ObservationIgnored private var isPreparing = false
    private(set) var restoreProblem: String?
    /// What was typed, also while the window is closed.
    var typed = ""

    init(_ store: Store, _ secrets: any Secrets) {
        (self.store, self.secrets) = (store, secrets)
        if let text = store.setting(Self.setting) { choice = try? JSONDecoder().decode(Choice.self, from: Data(text.utf8)) }
    }

    // MARK: The choices

    var isOn: Bool { choice != nil }
    var often: BackupFolder.Often {
        get { choice.flatMap { BackupFolder.Often(rawValue: $0.often) } ?? .daily }
        set { choice?.often = newValue.rawValue; runIfDue() }
    }
    var folder: URL? { choice.map { URL(filePath: $0.folder, directoryHint: .isDirectory) } }
    var parts: Backup.Parts { choice?.parts ?? Self.usualParts }
    func include(_ part: Backup.Parts, _ isIn: Bool) { if isIn { choice?.parts.insert(part) } else { choice?.parts.remove(part) } }

    /// Says what is wrong with a folder, or nothing.
    private func objection(to folder: URL) -> String? {
        let own = store.home.root.resolvingSymlinksInPath().path + "/", there = folder.resolvingSymlinksInPath().path + "/"
        if there.hasPrefix(own) { return "Verso’s own folder would be lost together with your data. Choose another one." }
        return FileManager.default.isWritableFile(atPath: folder.path) ? nil : "Verso can’t write in that folder. Choose another one."
    }

    /// The key takes over half a second to make, and that is on purpose.
    func turnOn(password: String, in folder: URL) {
        guard !isTurningOn, BackupKey.objection(to: password, again: password) == nil else { return }
        isTurningOn = true
        Task {
            let key = await Task.detached { BackupKey.new(password: password) }.value
            isTurningOn = false
            _ = turnOn(key, in: folder)
        }
    }

    @discardableResult
    func turnOn(_ code: RecoveryCode, in folder: URL) -> Bool { turnOn(BackupKey(code), in: folder) }

    private func turnOn(_ key: BackupKey, in folder: URL) -> Bool {
        // The code of the restored backup is still on its way, and would take the place of this one.
        problem = Restore.owesSignIns(store.home) ? "Your restore isn’t complete yet. Unlock the Keychain and try again in a minute." : objection(to: folder)
        guard problem == nil else { look(); return false }
        guard BackupKey.keep(key, in: secrets) else { problem = "The key to your backups couldn’t be kept in your Keychain. Try again."; return false }
        choice = Choice(often: BackupFolder.Often.daily.rawValue, folder: folder.path, parts: Self.usualParts, since: clock(), hasPassword: key.hasPassword)
        run()
        return true
    }

    func move(to folder: URL) {
        problem = objection(to: folder)
        guard problem == nil, choice != nil else { return }
        choice?.folder = folder.path
        run()
    }

    /// The backups stay where they are, and what opened them still does.
    func turnOff() {
        choice = nil
        problem = nil
        _ = BackupKey.keep(nil, in: secrets)
    }

    private var isPaused: Bool { access(keyPath: \.isPaused); return Restore.owesSignIns(store.home) }

    func status(_ calendar: Calendar) -> String {
        if isBusy { return "Backing up…" }
        if let problem { return problem }
        if isPaused { return "Paused until the Keychain is unlocked. Your restore isn’t quite complete." }
        guard let last = choice?.last else { return "No backup yet." }
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone), time = last.formatted(style.hour().minute())
        let day = calendar.isDate(last, inSameDayAs: clock()) ? "today at \(time)" : last.formatted(style.day().month(.wide))
        return "Last one \(day)" + (choice?.size.map { ", \(Int64($0).formatted(.byteCount(style: .file)))" } ?? "") + ". " + ((choice?.leftOut?.formatted(.list(type: .and))).map { "It lacks \($0), which couldn’t be read." } ?? "Only your backup \(choice?.hasPassword == true ? "password" : "code") opens it.")
    }

    // MARK: Backing up

    /// Passwords and tokens from a restore that the Keychain takes only now.
    @ObservationIgnored var signInsCame: (Restore.Outcome) -> Void = { _ in }
    /// How soon a locked Keychain is asked again.
    @ObservationIgnored var patience = Duration.seconds(60)
    @ObservationIgnored private var bringing: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// Somebody has asked for a backup, and it comes once the restore is complete.
    @ObservationIgnored private var isWanted = false

    /// Called at every start, at midnight, when the Mac wakes up and when a disk is connected, so one that was missed is made up for.
    func look() { if Restore.owesSignIns(store.home) { bring(byHand: false) } else { runIfDue() } }

    /// Nothing is backed up before the last restore is complete.
    private func bring(byHand: Bool) {
        if byHand { isWanted = true }
        guard bringing == nil else { return }
        retry?.cancel()
        bringing = Task { [weak self, home = store.home, secrets] in
            let outcome = await Task.detached { Restore.bringSignIns(home, to: secrets) }.value
            guard let self else { return }
            bringing = nil
            if case .later = outcome {
                if isWanted { problem = "The Keychain is locked. Verso goes on by itself once it is unlocked." }
                retry = Task { [weak self, patience] in
                    try? await Task.sleep(for: patience)
                    if !Task.isCancelled { self?.look() }
                }
                return
            }
            withMutation(keyPath: \.isPaused) { (rests, problem) = (.distantPast, nil) }
            if outcome != .nothing { signInsCame(outcome) }
            if isWanted { isWanted = false; run() } else { runIfDue() }
        }
    }

    func runIfDue() {
        guard let choice, clock() >= rests, often.isDue(after: choice.last, at: clock(), store.calendar) else { return }
        run(byHand: false)
    }

    func run() { run(byHand: true) }

    private func run(byHand: Bool) {
        guard let choice, let folder, !isBusy, !isRestoring else { return }
        guard !Restore.owesSignIns(store.home) else { bring(byHand: byHand); return }
        (isBusy, problem) = (true, nil)
        let home = store.home, secrets = secrets, now = clock(), calendar = store.calendar
        work = Task.detached(priority: byHand ? .userInitiated : .background) { [weak self] in
            let result = Result {
                guard let key = BackupKey.kept(in: secrets) else { throw CheckProblem("The Keychain is locked. Verso tries again later.") }
                guard let key else { throw CheckProblem("The key to your backups is gone from your Keychain. Turn backups off and on again.") }
                return try BackupFolder.save(home, choice.parts, secrets: secrets, key: key, to: folder, now: now, calendar: calendar)
            }
            await self?.ended(result, at: now, in: folder, choice.since)
        }
    }

    private func ended(_ result: Result<Backup.Made, any Error>, at now: Date, in folder: URL, _ started: Date) {
        isBusy = false
        // Turned off, or sent somewhere else meanwhile.
        guard var choice else { return }
        guard choice.since == started, choice.folder == folder.path else { run(byHand: false); return }
        switch result {
        case .success(let made):
            (choice.last, choice.size, choice.leftOut, choice.mentioned) = (now, made.size, made.leftOut.isEmpty ? nil : made.leftOut, nil)
            self.choice = choice
            rests = .distantPast
        case .failure(let error):
            let isMissing = error is BackupFolder.Missing
            problem = isMissing ? "The folder “\(folder.lastPathComponent)” isn’t there right now. Verso looks again when a disk is connected or your Mac wakes up." : "That didn’t work. \(error.plainReason)"
            if !isMissing { rests = now.addingTimeInterval(6 * 3600) }
            // A disk is often left at home for a day. A week is worth a word.
            let isLate = now.timeIntervalSince(choice.last ?? choice.since) > 7 * 86_400
            let wasSaid = choice.mentioned.map { store.calendar.isDate($0, inSameDayAs: now) || isMissing && now.timeIntervalSince($0) < 7 * 86_400 } ?? false
            guard !wasSaid, isLate || !isMissing else { return }
            choice.mentioned = now
            self.choice = choice
            store.problem = "Your backup didn’t work. " + (isMissing ? "The folder “\(folder.lastPathComponent)” hasn’t been there for a while. You can choose another one in Settings." : error.plainReason)
        }
    }

    /// For tests.
    func settle() async { while let work, isBusy { await work.value; await Task.yield() } }

    // MARK: Bringing one back

    /// Whether the next start changes everything. Until then there is a way back.
    var isRestoring: Bool { access(keyPath: \.isRestoring); return Restore.isWaiting(store.home) }

    func open(_ file: URL) {
        guard !isPreparing, !isRestoring else { return }
        typed = ""
        restoreProblem = nil
        found = Found(file: file)
        // On the Mac that made it nobody has to look for the paper.
        look { [secrets] in (BackupKey.kept(in: secrets) ?? nil)?.key }
    }

    func enter() {
        guard !isLooking else { return }
        if let found, found.takesPassword {
            look { [typed] in (try? Backup.key(typed, for: found.file)) ?? nil }
            return
        }
        guard let code = RecoveryCode(typed) else { restoreProblem = "That isn’t a whole backup code. Check it letter by letter."; return }
        look { BackupKey(code) }
    }

    func cancel() { looks += 1; (isLooking, found, restoreProblem, typed) = (false, nil, nil, "") }

    private func look(_ key: @escaping @Sendable () -> BackupKey?) {
        guard let file = found?.file else { return }
        looks += 1
        let number = looks
        let isFirst = typed.isEmpty
        (isLooking, restoreProblem) = (true, nil)
        Task {
            let (result, takesPassword) = await Task.detached { (Result { () throws -> (BackupKey, Backup.Manifest) in
                guard let key = key() else { _ = try Backup.look(at: file, key: BackupKey(.new())); throw BackupProblem.wrongCode }
                return (key, try Backup.look(at: file, key: key))
            }, (try? Backup.takesPassword(file)) ?? false) }.value
            // Another one was chosen meanwhile.
            guard found?.file == file, looks == number else { return }
            isLooking = false
            found?.takesPassword = takesPassword
            switch result {
            case .success((let key, let manifest)): found = Found(file: file, key: key, takesPassword: takesPassword, manifest: manifest); typed = ""
            // Nobody has entered anything yet.
            case .failure(BackupProblem.wrongCode) where isFirst: break
            case .failure(BackupProblem.wrongCode) where takesPassword: restoreProblem = "That password doesn’t open this backup. Capital letters count."
            case .failure(let error): restoreProblem = error is BackupProblem ? Self.words(error) : "Verso can’t open “\(file.lastPathComponent)”. Check that it is still there and that you may read it."; if error as? BackupProblem != .wrongCode { found = nil }
            }
        }
    }

    /// Unpacks and checks everything. `restart` is called once it is ready.
    func restore(_ restart: @escaping () -> Void) {
        guard let found, let key = found.key, !isLooking, !isBusy, !isRestoring else { return }
        (isLooking, isPreparing, restoreProblem) = (true, true, nil)
        let home = store.home, secrets = secrets, now = clock()
        Task {
            let result = await Task.detached { Result { try Restore.prepare(found.file, key: key, for: home, secrets: secrets, now: now) } }.value
            (isLooking, isPreparing) = (false, false)
            withMutation(keyPath: \.isRestoring) {}
            switch result {
            case .success: (self.found, typed) = (nil, ""); restart()
            case .failure(let error): restoreProblem = Self.words(error)
            }
        }
    }

    func dontRestore() {
        do { try withMutation(keyPath: \.isRestoring) { try Restore.forget(store.home, secrets) } } catch { restoreProblem = "That didn’t work. \(error.plainReason)" }
    }

    static func words(_ error: any Error) -> String {
        switch error as? BackupProblem {
        case .wrongCode: "That code doesn’t fit this backup. Check it letter by letter."
        case .damaged: "This backup is damaged. Try an older one."
        case .notABackup: "That isn’t a backup of Verso."
        case .newer: "A newer version of Verso made this backup. Update Verso first."
        case nil: "That didn’t work. \(error.plainReason)"
        }
    }
}
