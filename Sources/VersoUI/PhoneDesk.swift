import AppKit
import Observation
import VersoCore

/// Passes on to the user's iPhone what Verso has to say while nobody is at the Mac.
///
/// In here it is only decided what goes, when and how often. How it gets there is up to the `PhoneLine`, which knows no way
/// without encryption.
@MainActor @Observable
final class PhoneDesk {
    // MARK: What Settings shows

    /// Pushover has taken a test, and the codes for it are in the Keychain.
    private(set) var isOn: Bool { didSet { save("phone.on", isOn ? "1" : "0") } }
    /// Also while somebody is at the Mac.
    var isAlways: Bool { didSet { save("phone.always", isAlways ? "1" : "0"); look() } }
    /// What has been typed so far. It outlives the panel, because fetching these codes in the browser closes that. It is never
    /// saved, and gone once the Keychain has it.
    var user = ""
    var token = ""
    /// Made by Verso. The iPhone has to be told.
    private(set) var key = PhoneAccess.newKey()
    private(set) var hasCopied = false
    /// Something the user is waiting for is on its way.
    private(set) var isBusy = false
    /// When a test got through. Whether the iPhone could read it is something only the user can see.
    private(set) var testedAt: Date?
    /// What went wrong the last time. nil as soon as something gets through.
    private(set) var problem: String?
    /// Settings starts with this part the next time, for somebody who comes back with a code or wants to know what went wrong.
    @ObservationIgnored var isLookedFor = false

    /// Whether everything is there that Verso can check by itself.
    var canConnect: Bool { PhoneAccess(user: user, token: token, key: key) != nil }

    // MARK: What it needs from outside

    @ObservationIgnored private let line: any PhoneLine
    @ObservationIgnored private let secrets: any Secrets
    @ObservationIgnored private let save: @MainActor (_ key: String, _ value: String?) -> Void
    /// Whether nobody has dealt with it yet.
    @ObservationIgnored var isOpen: (Preferences.Unanswered) -> Bool = { _ in true }
    /// Not locked, and the display is on.
    @ObservationIgnored var isHere: () -> Bool = Presence.isHere
    /// Seconds since anything was touched.
    @ObservationIgnored var idleTime: () -> Double = { 0 }
    /// Something was sent, and somebody is here to see it.
    @ObservationIgnored var sent: () -> Void = {}
    /// Pushover doesn't want what it gets. Said once, and not again before something has got through or Verso was restarted.
    @ObservationIgnored var complain: (_ why: String) -> Void = { _ in }
    /// A line at the bottom of the panel, with a way back if there is one.
    @ObservationIgnored var say: (_ text: String, _ undo: (@MainActor () -> Void)?) -> Void = { _, _ in }
    /// These two reach beyond the app. Only the installed one lets them, see `reachOut`.
    @ObservationIgnored var copy: (String) -> Void = { _ in }
    @ObservationIgnored var browse: (URL) -> Void = { _ in }

    /// Untouched for this long, the Mac counts as left.
    @ObservationIgnored var patience: TimeInterval = 120
    /// After the first failure, the second and so on. The last one stays.
    @ObservationIgnored var pauses: [TimeInterval] = [15, 60, 300, 900]
    /// After waking.
    @ObservationIgnored var wakePause: TimeInterval = 15
    /// How long the Mac may be kept from falling asleep.
    @ObservationIgnored var lastMinute: TimeInterval = 5

    // MARK: What it remembers

    /// Something that waits for nobody to be here.
    private struct Waiting: Codable, Equatable {
        var about: Preferences.Unanswered
        /// How often it went out without a word about whether it arrived.
        var tries = 0
        /// What it says is not kept over a restart. It is asked for again then.
        var message: PhoneMessage?
        private enum CodingKeys: CodingKey { case about, tries }
    }

    private struct Memory: Codable, Equatable {
        var waiting: [Waiting] = []
        /// What needs no telling any more, the latest last. Enough to recognise what comes up again after a restart.
        var told: [Preferences.Unanswered] = []
    }

    @ObservationIgnored private var memory: Memory {
        didSet { if memory != oldValue { save("phone.memory", (try? JSONEncoder().encode(memory)).map { String(decoding: $0, as: UTF8.self) }) } }
    }
    @ObservationIgnored private var hasComplained = false
    /// Announced a moment ago, so nobody can have dealt with it yet.
    @ObservationIgnored private var fresh: Set<Preferences.Unanswered> = []
    /// What is on its way right now, without what has been dealt with since.
    @ObservationIgnored private var flying: [Waiting]?
    /// Can be waited for without the main thread doing anything.
    @ObservationIgnored private let flight = DispatchGroup()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var failures = 0
    // Measured by how long the Mac has been awake, so setting its clock doesn't shift them.
    @ObservationIgnored private var retryAt = 0.0
    @ObservationIgnored private var wokeAt = -Double.infinity
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var isStopped = false

    /// When it looks again. nil while there is no reason to.
    var nextLook: Date? { timer?.fireDate }

    init(line: any PhoneLine, secrets: any Secrets, saved: (_ key: String) -> String?, save: @escaping @MainActor (_ key: String, _ value: String?) -> Void) {
        (self.line, self.secrets, self.save) = (line, secrets, save)
        (isOn, isAlways) = (saved("phone.on") == "1", saved("phone.always") == "1")
        memory = saved("phone.memory").flatMap { try? JSONDecoder().decode(Memory.self, from: Data($0.utf8)) } ?? Memory()
    }

    // MARK: Something was announced

    /// It goes on to the iPhone as soon as nobody is here, unless somebody deals with it before that. Never twice.
    func offer(_ message: PhoneMessage, about: Preferences.Unanswered) {
        guard isOn, !isStopped, !memory.told.contains(about), !memory.waiting.contains(where: { $0.about == about }) else { return }
        var new = memory
        // A reminder that rings again says the same as before.
        if let reminder = about.reminder { new.waiting.removeAll { $0.about.reminder == reminder } }
        new.waiting.append(Waiting(about: about, message: message))
        memory = new
        fresh.insert(about)
        // What arrives together is announced one by one, so this lets the others catch up.
        look(in: 0)
    }

    /// Somebody has answered, read or put these away.
    func settle(_ isSettled: (Preferences.Unanswered) -> Bool) {
        if memory.waiting.contains(where: { isSettled($0.about) }) { memory.waiting.removeAll { isSettled($0.about) } }
        flying?.removeAll { isSettled($0.about) }
    }

    /// After a restart, with what there still is to say about something, if anything.
    func resume(_ message: (Preferences.Unanswered) -> PhoneMessage?) {
        if !memory.waiting.isEmpty { memory.waiting = memory.waiting.compactMap { waiting in message(waiting.about).map { Waiting(about: waiting.about, tries: waiting.tries, message: $0) } } }
        look()
    }

    // MARK: When to send

    var isSomebodyHere: Bool { isHere() && idleTime() < patience }

    /// Seconds until something may go, if nothing changes before that. Less than 0 when it may.
    private func wait(isGone: Bool) -> TimeInterval {
        if isGone { return retryAt - now }
        // Whoever opens the lid may be about to sit down, and Wi-Fi needs a moment as well.
        return max(retryAt - now, wokeAt + wakePause - now, !isAlways && isHere() ? patience - idleTime() : 0)
    }

    /// Sends what may go, or finds out when that could be. `isGone` is for when somebody has certainly just left.
    func look(isGone: Bool = false) {
        timer?.invalidate(); timer = nil
        // While something is on its way, the next look comes as soon as it is clear how that went.
        guard isOn, !isStopped, flying == nil else { return }
        let open = memory.waiting.filter { fresh.contains($0.about) || isOpen($0.about) }
        fresh = []
        if open.count < memory.waiting.count { memory.waiting = open }
        guard !open.isEmpty else { return }
        let wait = wait(isGone: isGone)
        if wait > 0 { look(in: max(wait, 0.05)) } else { send(open) }
    }

    private func look(in seconds: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = min(seconds / 10, 10)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The Mac is about to sleep, and waits a little for whoever asks it to. What still has to go goes now or hours later.
    func sleep() {
        look(isGone: true)
        timer?.invalidate(); timer = nil
        if flying != nil { _ = flight.wait(timeout: .now() + lastMinute) }
    }

    /// The Mac is awake again, perhaps somewhere else, so earlier failures mean nothing any more.
    func wake() {
        (wokeAt, retryAt, failures) = (now, 0, 0)
        look()
    }

    /// What is on its way gets a moment to leave, since it counts as told already.
    func stop() {
        isStopped = true
        timer?.invalidate(); timer = nil
        if flying != nil { _ = flight.wait(timeout: .now() + min(lastMinute, 2)) }
    }

    // MARK: Sending

    /// Up to three go one by one. More of them become a single message with a list.
    private static func pack(_ things: [Waiting]) -> [(message: PhoneMessage, about: Set<Preferences.Unanswered>)] {
        guard things.count > 3 else { return things.compactMap { thing in thing.message.map { ($0, [thing.about]) } } }
        let messages = things.compactMap(\.message)
        let lines = messages.prefix(8).map { WatchJudge.clip($0.title, to: 60) } + (messages.count > 8 ? ["and \(messages.count - 8) more"] : [])
        return [(PhoneMessage(title: "\(messages.count) things are waiting for you", text: lines.joined(separator: "\n"), date: messages.map(\.date).max() ?? .now), Set(things.map(\.about)))]
    }

    /// Everything that can take a moment: the Keychain and the network.
    @concurrent nonisolated private static func hand(_ message: PhoneMessage, to line: any PhoneLine, _ secrets: any Secrets) async -> PhoneOutcome {
        switch secrets.phone {
        case .ready(let access): await line.send(message, with: access)
        case .missing: .refused("The codes are missing from your Keychain. Disconnect, and enter them once more.")
        case .notNow: .failed("Your Keychain can’t be read right now.", mayHaveArrived: false)
        }
    }

    private func send(_ things: [Waiting]) {
        let parcels = Self.pack(things)
        // They count as told before they leave. Should Verso end in the middle of it, nothing is ever told twice.
        memory = Memory(told: Array((memory.told + things.map(\.about)).suffix(200)))
        flying = things
        flight.enter()
        // One after the other, and none of it needs the main thread, which may be holding up the Mac's sleep.
        let work = Task.detached(priority: .userInitiated) { [line, secrets, flight, messages = parcels.map(\.message)] in
            defer { flight.leave() }
            var outcomes: [PhoneOutcome] = []
            for message in messages {
                outcomes.append(await Self.hand(message, to: line, secrets))
                // What one of them ran into waits for the others as well.
                if outcomes.last != .delivered { break }
            }
            return outcomes
        }
        Task { landed(parcels.map(\.about), await work.value) }
    }

    private func landed(_ parcels: [Set<Preferences.Unanswered>], _ outcomes: [PhoneOutcome]) {
        let left = flying ?? []
        flying = nil
        guard isOn else { return }
        var back: [Waiting] = []
        for (i, parcel) in parcels.enumerated() {
            var things = left.filter { parcel.contains($0.about) }
            if i < outcomes.count {
                guard case .failed(_, let mayHaveArrived) = outcomes[i] else { continue }
                if mayHaveArrived { for j in things.indices { things[j].tries += 1 } }
                // It may well be on the iPhone, three times over.
                things.removeAll { $0.tries >= 3 }
            }
            back += things
        }
        if !back.isEmpty {
            let again = Set(back.map(\.about))
            memory = Memory(waiting: back + memory.waiting, told: memory.told.filter { !again.contains($0) })
        }
        switch outcomes.last {
        case .delivered: itWorks()
        case .refused(let why):
            fail(why)
            if !hasComplained { hasComplained = true; complain(why) }
        case .failed(let why, _): fail(back.isEmpty ? why : why + " Verso tries again by itself.")
        case nil: break
        }
        if outcomes.first == .delivered, isSomebodyHere { sent() }
        look()
    }

    private func itWorks() { (failures, retryAt, problem, hasComplained) = (0, 0, nil, false) }

    /// Pushover asks not to be pressed. Whoever keeps sending what it doesn't want is shut out.
    private func fail(_ why: String) {
        problem = why
        retryAt = now + pauses[min(failures, pauses.count - 1)]
        failures += 1
    }

    // MARK: Setting it up

    private static func test() -> PhoneMessage { PhoneMessage(title: "Verso can reach you here", text: "If you can read this, your iPhone has the right key.") }

    /// Tries the codes that were typed in. Only when Pushover takes them are they kept.
    func connect() {
        guard !isOn, !isBusy, let access = PhoneAccess(user: user, token: token, key: key) else { return }
        (isBusy, problem) = (true, nil)
        Task {
            defer { isBusy = false }
            switch await line.send(Self.test(), with: access) {
            case .delivered:
                guard await keep(access) else { problem = "It’s on its way to your iPhone, but your Keychain didn’t take the codes. Try again in a moment."; return }
                itWorks()
                (isOn, testedAt, isLookedFor) = (true, .now, false)
                (user, token, key, hasCopied) = ("", "", PhoneAccess.newKey(), false)
                sent()
            case .refused(let why): problem = why + " Check both codes and try again."
            case .failed(let why, _): problem = why + " Try again in a moment."
            }
        }
    }

    @concurrent nonisolated private func keep(_ access: PhoneAccess?) async -> Bool { secrets.setPhone(access) }
    @concurrent nonisolated private func kept() async -> PhoneKeys { secrets.phone }

    func test() {
        guard isOn, !isBusy else { return }
        (isBusy, testedAt) = (true, nil)
        Task {
            defer { isBusy = false }
            switch await Self.hand(Self.test(), to: line, secrets) {
            case .delivered:
                itWorks()
                testedAt = .now
                sent()
                look()
            case .refused(let why), .failed(let why, _): problem = why
            }
        }
    }

    func disconnect() {
        guard isOn, !isBusy else { return }
        Task {
            let before = await kept()
            guard await keep(nil) else { problem = "Your Keychain didn’t let go of the codes. Try again in a moment."; return }
            (isOn, testedAt, problem) = (false, nil, nil)
            memory.waiting = []
            look()
            guard case .ready(let access) = before else { return }
            say("Your iPhone is disconnected") { [self] in reconnect(access) }
        }
    }

    private func reconnect(_ access: PhoneAccess) {
        guard !isOn else { return }
        Task {
            if await keep(access) { isOn = true; return }
            // Then they are at least back where they were typed in.
            (user, token, key, problem) = (access.user, access.token, access.key, "Your Keychain didn’t take the codes back. Connect once more in a moment.")
        }
    }

    /// The one for the iPhone: what Verso has made, or what is in use already.
    func copyKey() {
        guard isOn else { copy(key); hasCopied = true; say("Copied", nil); return }
        Task {
            guard case .ready(let access) = await kept() else { say("Your Keychain can’t be read right now. Try again in a moment.", nil); return }
            copy(access.key)
            say("Copied", nil)
        }
    }

    /// Marked as confidential, so that clipboard managers leave it out. It is not kept on this Mac, though: with the iPhone close
    /// by, macOS hands it over, and it can be pasted right there.
    static func put(_ secret: String, on board: NSPasteboard) {
        board.clearContents()
        board.setString(secret, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }

    /// For the installed app. A test must neither touch the clipboard nor open a browser.
    func reachOut() {
        copy = { Self.put($0, on: .general) }
        browse = { NSWorkspace.shared.open($0) }
    }
}

// MARK: In the app

extension Controller {
    func connectPhone() {
        phone.isHere = { [weak self] in self?.isHere() ?? true }
        phone.idleTime = { [weak self] in self?.idleTime() ?? 0 }
        phone.isOpen = { [weak self] in self?.message(about: $0) != nil }
        phone.sent = { [weak self] in self?.perform([.send], else: nil) }
        model.isAttended = { [phone] in phone.isSomebodyHere }
        phone.say = { [weak self] in self?.model.say($0, undo: $1) }
        model.setUpPhone = { [weak self] in
            // Settings may be open at another place.
            self?.closePanel(); self?.releasePanel()
            self?.phone.isLookedFor = true
            self?.showPanel(settings: true)
        }
        phone.complain = { [weak self] why in
            guard let self else { return }
            say(SpeechNote(title: "That didn’t reach your iPhone", text: why, tint: Theme.warn, choices: [.init(title: "Settings", isMain: true) { [weak self] in self?.model.setUpPhone() }]))
        }
    }

    /// What the iPhone is told about an alert or a ring. nil once somebody has dealt with it.
    private func message(about: Preferences.Unanswered) -> PhoneMessage? {
        if let alert = store.alerts.first(where: { $0.id == about.alert && !$0.seen }) {
            // The same words as in the bubble.
            let note = note(for: alert)
            return PhoneMessage(title: note.title, text: ([note.text] + note.details.map { "\($0.label): \($0.value)" }).filter { !$0.isEmpty }.joined(separator: "\n"), link: alert.link, date: alert.createdAt)
        }
        // Birthdays and the like. Whoever has closed the dialog knows about them.
        if let key = about.mention { return model.calendars.due().first { $0.keys.contains(key) }.map { mention in
            let note = model.calendars.note(about: [mention])
            return PhoneMessage(title: note.title, text: note.text, date: min(mention.start ?? .now, .now))
        } }
        // What an assistant has answered, until somebody has looked at it.
        if let id = about.answer { return store.unreadAnswer(id).map { chat, answer in
            let (title, text) = news(answer, in: chat, longest: 600)
            return PhoneMessage(title: title, text: text)
        } }
        guard let rang = about.rang, let reminder = store.reminders.first(where: { $0.id == about.reminder }), !isOver(reminder.id, rang) else { return nil }
        return PhoneMessage(title: reminder.title, text: reminder.notes, date: Due(text: rang)?.date(calendar: store.calendar) ?? .now)
    }

    func tellPhone(_ about: Preferences.Unanswered) { if let message = message(about: about) { phone.offer(message, about: about) } }
    func resumePhone() { phone.resume(message) }

    /// Whatever has left the list since has been answered here.
    func settlePhone(_ before: [SpeechNote]) {
        let alerts = Set(before.flatMap(\.alerts)).subtracting(notes.flatMap(\.alerts)), reminders = Set(before.flatMap { $0.reminders.map(\.id) }).subtracting(notes.flatMap { $0.reminders.map(\.id) })
        if !alerts.isEmpty || !reminders.isEmpty { phone.settle { alerts.contains($0.alert ?? 0) || reminders.contains($0.reminder ?? 0) } }
        let mentions = Set(before.flatMap(\.mentions).flatMap(\.keys)).subtracting(notes.flatMap(\.mentions).flatMap(\.keys))
        if !mentions.isEmpty { phone.settle { $0.mention.map(mentions.contains) ?? false } }
        // Answers leave the list by themselves, and that only means something while there is somebody to see it.
        let answers = Set(before.compactMap(\.answer)).subtracting(notes.compactMap(\.answer))
        if !answers.isEmpty, phone.isSomebodyHere { phone.settle { answers.contains($0.answer ?? 0) } }
    }
}
