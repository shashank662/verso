import AppKit
import Observation
import Synchronization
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
    /// What there is to say about it at this moment. nil while there is nothing, as about something private during work.
    @ObservationIgnored var words: (Preferences.Unanswered) -> PhoneMessage? = { _ in nil }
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
    @ObservationIgnored var board: NSPasteboard?
    @ObservationIgnored var browse: (URL) -> Void = { _ in }

    /// Untouched for this long, the Mac counts as left.
    @ObservationIgnored var patience: TimeInterval = 120
    /// After the first failure, the second and so on. The last one stays.
    @ObservationIgnored var pauses: [TimeInterval] = [15, 60, 300, 900]
    /// After waking.
    @ObservationIgnored var wakePause: TimeInterval = 15
    /// How long the Mac may be kept from falling asleep.
    @ObservationIgnored var lastMinute: TimeInterval = 5
    /// How long the key stays on the clipboard.
    @ObservationIgnored var keyTime: TimeInterval = 180

    // MARK: What it remembers

    /// Something that waits for nobody to be here. What it says is not kept, because it can be something else by the time it goes.
    private struct Waiting: Codable, Equatable {
        var about: Preferences.Unanswered
        /// When it came up. nil if an older version has noted it down.
        var date: Date?
        /// How often it went out without a word about whether it arrived.
        var tries = 0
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
    /// Announced a moment ago with “Always”. It goes even if it counted as read right away, because the page with it was open.
    @ObservationIgnored private var fresh: Set<Preferences.Unanswered> = []

    /// Something that comes back from another thread. The main thread can wait for it, since it has no part in it.
    private final class Coming<Value: Sendable>: Sendable {
        private let isOut = DispatchGroup()
        private let value = Mutex<Value?>(nil)
        init() { isOut.enter() }
        func land(_ value: Value) { self.value.withLock { $0 = value }; isOut.leave() }
        /// nil if it isn't there by then.
        func value(by end: DispatchTime) -> Value? { isOut.wait(timeout: end) == .success ? value.withLock { $0 } : nil }
    }

    /// One message on its way.
    private final class Flight {
        /// What it is about, without what has been dealt with since.
        var things: [Waiting]
        let outcome = Coming<PhoneOutcome>()
        init(_ things: [Waiting]) { self.things = things }
    }

    /// Never more than one, because between two of them everything can change.
    @ObservationIgnored private var flight: Flight?
    /// The codes, on their way from the Keychain. That can take seconds.
    @ObservationIgnored private var reading: Coming<PhoneKeys>?
    @ObservationIgnored private var isDisconnecting = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var failures = 0
    // Measured by how long the Mac has been awake, so setting its clock doesn't shift them.
    @ObservationIgnored private var retryAt = 0.0
    @ObservationIgnored private var wokeAt = -Double.infinity
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var isStopped = false
    /// Which state of the clipboard is the one with the key, and when that is over.
    @ObservationIgnored private var copied: (count: Int, timer: Timer)?

    /// When it looks again. nil while there is no reason to.
    var nextLook: Date? { timer?.fireDate }
    /// Something is on its way.
    var isSending: Bool { reading != nil || flight != nil }
    /// When the key is taken off the clipboard. nil while it isn't there.
    var keyLeaves: Date? { copied?.timer.fireDate }

    init(line: any PhoneLine, secrets: any Secrets, saved: (_ key: String) -> String?, save: @escaping @MainActor (_ key: String, _ value: String?) -> Void) {
        (self.line, self.secrets, self.save) = (line, secrets, save)
        (isOn, isAlways) = (saved("phone.on") == "1", saved("phone.always") == "1")
        memory = saved("phone.memory").flatMap { try? JSONDecoder().decode(Memory.self, from: Data($0.utf8)) } ?? Memory()
    }

    // MARK: Something was announced

    /// It goes on to the iPhone as soon as nobody is here, unless somebody deals with it before that.
    func offer(_ about: Preferences.Unanswered, date: Date) {
        guard isOn, !isStopped, !memory.told.contains(where: about.isSame) else { return }
        // Not every sleep that is announced happens.
        isAsleep = false
        if !memory.waiting.contains(where: { $0.about.isSame(as: about) }) {
            // A reminder that rings again says the same as before.
            memory.waiting = memory.waiting.filter { !$0.about.isSameReminder(as: about) } + [Waiting(about: about, date: date)]
            if isAlways { fresh.insert(about) }
        }
        // What arrives together is announced one by one, so this lets the others catch up.
        look(in: 0)
    }

    /// Try again reuses the answer's number. A late failure of the old delivery mustn't put it back in line.
    func retrying(_ answer: Int) {
        settle { $0.answer == answer }
        fresh = fresh.filter { $0.answer != answer }
        memory.told.removeAll { $0.answer == answer }
    }

    /// Somebody has answered, read or put these away.
    func settle(_ isSettled: (Preferences.Unanswered) -> Bool) {
        if memory.waiting.contains(where: { isSettled($0.about) }) { memory.waiting.removeAll { isSettled($0.about) } }
        flight?.things.removeAll { isSettled($0.about) }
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
    func look(isGone: Bool = false) { look(isGone: isGone, with: nil) }

    private func look(isGone: Bool, with keys: PhoneKeys?) {
        timer?.invalidate(); timer = nil
        // While something is on its way, the next look comes as soon as it is clear how that went.
        guard isOn, !isStopped, !isAsleep, !isDisconnecting, flight == nil, reading == nil else { return }
        let open = memory.waiting.filter { fresh.contains($0.about) || isOpen($0.about) }
        if open.count < memory.waiting.count { memory.waiting = open }
        let ready = open.compactMap { thing in message(thing).map { (thing, $0) } }, wait = wait(isGone: isGone)
        guard !ready.isEmpty, wait <= 0 else {
            fresh = []
            if !ready.isEmpty { look(in: max(wait, 0.05)) }
            return
        }
        // Everything goes on waiting until the codes are there. Then it looks again who is here and what may go.
        guard let keys else { read(); return }
        // Up to three go one by one. More of them become a single message with a list.
        send(ready.count > 3 ? ready : [ready[0]], with: keys)
    }

    /// What couldn't be said a moment ago may be possible now.
    func lookSoon() { if isOn, !memory.waiting.isEmpty { look(in: 0) } }

    private func look(in seconds: TimeInterval) {
        timer?.invalidate()
        timer = after(seconds) { $0.look() }
    }

    private func after(_ seconds: TimeInterval, _ action: @escaping @MainActor (PhoneDesk) -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { if let self { action(self) } } }
        timer.tolerance = min(seconds / 10, 10)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// The Mac is about to sleep, and waits a little for whoever asks it to. What still has to go goes now or hours later. Until
    /// this is through nobody can come back, so all of it goes in one go.
    func sleep() {
        let end = DispatchTime.now() + lastMinute
        isAsleep = false
        look(isGone: true)
        while true {
            if let flight, let outcome = flight.outcome.value(by: end) { landed(flight, outcome, isGone: true) }
            else if flight == nil, let reading, let keys = reading.value(by: end) { self.reading = nil; look(isGone: true, with: keys) }
            else { break }
        }
        timer?.invalidate(); timer = nil
        // What is left waits, even if something lands in one of the short moments in which macOS wakes up by itself.
        isAsleep = true
    }

    /// The Mac is awake again, perhaps somewhere else, so earlier failures mean nothing any more.
    func wake() {
        (isAsleep, wokeAt, retryAt, failures) = (false, now, 0, 0)
        look()
    }

    /// What is on its way gets a moment to leave, since it counts as told already. The rest goes on waiting after the next start.
    func stop() {
        isStopped = true
        timer?.invalidate(); timer = nil
        takeBackKey()
        if let flight, let outcome = flight.outcome.value(by: .now() + min(lastMinute, 2)) { landed(flight, outcome) }
    }

    // MARK: Sending

    /// In the words it has right now. It can have been corrected since it came up, or be private by now.
    private func message(_ thing: Waiting) -> PhoneMessage? {
        guard var message = words(thing.about) else { return nil }
        if let date = thing.date { message.date = date }
        return message
    }

    /// One of them stays as it is. Several become a list.
    private static func pack(_ messages: [PhoneMessage]) -> PhoneMessage {
        guard messages.count > 1 else { return messages[0] }
        let lines = messages.prefix(8).map { WatchJudge.clip($0.title, to: 60) } + (messages.count > 8 ? ["and \(messages.count - 8) more"] : [])
        return PhoneMessage(title: "\(messages.count) things are waiting for you", text: lines.joined(separator: "\n"), date: messages.map(\.date).max() ?? .now)
    }

    /// Gets the codes for one message. They are never kept for a later one.
    private func read() {
        let reading = Coming<PhoneKeys>()
        self.reading = reading
        Task.detached(priority: .userInitiated) { [secrets, weak self] in
            let keys = secrets.phone
            reading.land(keys)
            await self?.haveRead(reading, keys)
        }
    }

    private func haveRead(_ reading: Coming<PhoneKeys>, _ keys: PhoneKeys) {
        // Whoever has waited for them has used them already.
        guard reading === self.reading else { return }
        self.reading = nil
        look(isGone: false, with: keys)
    }

    @concurrent nonisolated private static func hand(_ message: PhoneMessage, to line: any PhoneLine, _ keys: PhoneKeys) async -> PhoneOutcome {
        switch keys {
        case .ready(let access): await line.send(message, with: access)
        case .missing: .refused("The codes are missing from your Keychain. Disconnect, and enter them once more.")
        case .notNow: .failed("Your Keychain can’t be read right now.", mayHaveArrived: false)
        }
    }

    private func send(_ parcel: [(thing: Waiting, message: PhoneMessage)], with keys: PhoneKeys) {
        let message = Self.pack(parcel.map(\.message)), things = parcel.map(\.thing), about = Set(things.map(\.about)), flight = Flight(things)
        // Only this counts as told, and that is saved before it leaves. Should Verso end in the middle of it, nothing is told twice,
        // and what waits behind it is not lost.
        memory = Memory(waiting: memory.waiting.filter { !about.contains($0.about) }, told: Array((memory.told + things.map(\.about)).suffix(200)))
        fresh.subtract(about)
        self.flight = flight
        let coming = flight.outcome
        // None of it needs the main thread, which may be holding up the Mac's sleep.
        Task.detached(priority: .userInitiated) { [line, weak self] in
            let outcome = await Self.hand(message, to: line, keys)
            coming.land(outcome)
            await self?.landed(coming, outcome)
        }
    }

    private func landed(_ coming: Coming<PhoneOutcome>, _ outcome: PhoneOutcome) {
        // Whoever has waited for it has seen to this already.
        if let flight, flight.outcome === coming { landed(flight, outcome) }
    }

    private func landed(_ flight: Flight, _ outcome: PhoneOutcome, isGone: Bool = false) {
        self.flight = nil
        var back: [Waiting] = []
        if case .failed(_, let mayHaveArrived) = outcome {
            back = flight.things.map { var thing = $0; thing.tries += mayHaveArrived ? 1 : 0; return thing }
            // It may well be on the iPhone, three times over. And a reminder that has rung again since says the same.
            back.removeAll { thing in thing.tries >= 3 || memory.waiting.contains { $0.about.isSameReminder(as: thing.about) } }
        }
        if !back.isEmpty {
            let again = Set(back.map(\.about))
            memory = Memory(waiting: back + memory.waiting, told: memory.told.filter { !again.contains($0) })
        }
        guard isOn else { return }
        switch outcome {
        case .delivered: itWorks()
        case .refused(let why):
            fail(why)
            if !hasComplained, !isStopped { hasComplained = true; complain(why) }
        case .failed(let why, _): fail(back.isEmpty ? why : why + " Verso tries again by itself.")
        }
        look(isGone: isGone)
        // Once for all that went in a row.
        if outcome == .delivered, !isSending, !isGone, !isStopped, isSomebodyHere { sent() }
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
                // It begins with what comes up from now on, whatever is left from an earlier connection.
                (memory.waiting, flight) = ([], nil)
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
            let keys = await kept()
            guard !isStopped else { return }
            switch await Self.hand(Self.test(), to: line, keys) {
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
        (isBusy, isDisconnecting) = (true, true)
        Task {
            defer { (isBusy, isDisconnecting) = (false, false); look() }
            let before = await kept()
            guard await keep(nil) else { problem = "Your Keychain didn’t let go of the codes. Try again in a moment."; return }
            // What is waiting stays until somebody connects anew, because this can be taken back.
            (isOn, testedAt, problem) = (false, nil, nil)
            guard case .ready(let access) = before else { return }
            say("Your iPhone is disconnected") { [self] in reconnect(access) }
        }
    }

    private func reconnect(_ access: PhoneAccess) {
        guard !isOn else { return }
        Task {
            if await keep(access) { isOn = true; look(); return }
            // Then they are at least back where they were typed in.
            (user, token, key, problem) = (access.user, access.token, access.key, "Your Keychain didn’t take the codes back. Connect once more in a moment.")
        }
    }

    /// The one for the iPhone: what Verso has made, or what is in use already.
    func copyKey() {
        guard isOn else { put(key); hasCopied = true; return }
        Task {
            guard case .ready(let access) = await kept() else { say("Your Keychain can’t be read right now. Try again in a moment.", nil); return }
            put(access.key)
        }
    }

    /// Onto the clipboard, for a few minutes. It is not kept on this Mac: with the iPhone close by, macOS hands it over, and it can
    /// be pasted right there.
    private func put(_ secret: String) {
        guard !isStopped else { return }
        say("Copied for \(WatchJudge.wait(keyTime))", nil)
        guard let board else { return }
        copied?.timer.invalidate()
        copied = (board.putPrivately(secret), after(keyTime) { $0.takeBackKey() })
    }

    /// Unless something else has been copied since. That is none of its business.
    private func takeBackKey() {
        guard let copied else { return }
        copied.timer.invalidate()
        self.copied = nil
        if board?.changeCount == copied.count { board?.clearContents() }
    }

    /// For the installed app. A test must neither touch the clipboard nor open a browser.
    func reachOut(_ open: @escaping (URL) -> Void) {
        board = .general
        browse = open
    }
}

private extension Preferences.Unanswered {
    /// A calendar entry has several, with spaces in between. It loses some of them when it gets another name, for example.
    var keys: Set<String> { Set((mention ?? "").split(separator: " ").map(String.init)) }
    func isSame(as other: Self) -> Bool { self == other || !keys.isDisjoint(with: other.keys) }
    func isAbout(_ mention: Mention) -> Bool { !keys.isDisjoint(with: mention.keys) }
    func isSameReminder(as other: Self) -> Bool { reminder != nil && reminder == other.reminder }
}

// MARK: In the app

extension Controller {
    func connectPhone() {
        phone.isHere = { [weak self] in self?.isHere() ?? true }
        phone.idleTime = { [weak self] in self?.idleTime() ?? 0 }
        phone.isOpen = { [weak self] in self?.isUnanswered($0) ?? false }
        phone.words = { [weak self] in self?.message(about: $0) }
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
            say(SpeechNote(title: "That didn’t reach your iPhone", text: why, mood: .warn, choices: [.init(title: "Settings", isMain: true) { [weak self] in self?.model.setUpPhone() }]))
        }
    }

    /// Whether nobody has answered, read or closed it yet.
    private func isUnanswered(_ about: Preferences.Unanswered) -> Bool {
        if let feature = about.feature, !prefs.isOn(feature) { return false }
        if let id = about.alert { return store.alerts.contains { $0.id == id && !$0.seen } }
        if let id = about.answer { return store.unreadAnswer(id) != nil }
        // Birthdays and the like stand in a dialog until somebody closes it. Before the calendars have been read nobody knows.
        if about.mention != nil { return model.calendars.access == .unasked || notes.contains { $0.mentions.contains(where: about.isAbout) } }
        guard let id = about.reminder, let rang = about.rang else { return false }
        return !isOver(id, rang)
    }

    /// What there is to say about it right now, in the same words as here.
    private func message(about: Preferences.Unanswered) -> PhoneMessage? {
        if let feature = about.feature, !prefs.isOn(feature) { return nil }
        if let alert = store.alerts.first(where: { $0.id == about.alert }) {
            guard !model.isHeldBack(alert) else { return nil }
            let note = note(for: alert)
            return PhoneMessage(title: note.title, text: ([note.text] + note.details.map { "\($0.label): \($0.value)" }).filter { !$0.isEmpty }.joined(separator: "\n"), link: alert.link, date: alert.createdAt)
        }
        // Only what may be said at this time, and in the words for it.
        if about.mention != nil { return model.calendars.due().first(where: about.isAbout).map { mention in
            let note = model.calendars.note(about: [mention])
            return PhoneMessage(title: note.title, text: note.text, date: min(mention.start ?? .now, .now))
        } }
        if let id = about.answer { return store.unreadAnswer(id).map { chat, answer in
            let (title, text) = news(answer, in: chat, longest: 600)
            return PhoneMessage(title: title, text: text)
        } }
        guard let rang = about.rang, let reminder = store.reminders.first(where: { $0.id == about.reminder }) else { return nil }
        return PhoneMessage(title: reminder.title, text: reminder.notes, date: Due(text: rang)?.date(calendar: store.calendar) ?? .now)
    }

    /// Something was announced.
    func tellPhone(_ about: Preferences.Unanswered) {
        guard phone.isOn else { return }
        var about = about
        // With all of its keys, as nobody can tell which of them it keeps.
        if about.mention != nil { about.mention = model.calendars.due().first(where: about.isAbout)?.keys.sorted().joined(separator: " ") }
        // An alert about private mail may have to wait. It is remembered all the same.
        let date = store.alerts.first { $0.id == about.alert }?.createdAt ?? message(about: about)?.date
        if isUnanswered(about), let date { phone.offer(about, date: date) }
    }

    /// Whatever has left the list since has been answered here.
    func settlePhone(_ before: [SpeechNote]) {
        let alerts = Set(before.flatMap(\.alerts)).subtracting(notes.flatMap(\.alerts)), reminders = Set(before.flatMap { $0.reminders.map(\.id) }).subtracting(notes.flatMap { $0.reminders.map(\.id) })
        if !alerts.isEmpty || !reminders.isEmpty { phone.settle { alerts.contains($0.alert ?? 0) || reminders.contains($0.reminder ?? 0) } }
    }

    /// An answer can make way for the next one without ever being read. Only a deliberate dismissal counts here.
    func closedAnswers(_ closed: [SpeechNote]) {
        let answers = Set(closed.compactMap(\.answer))
        if !answers.isEmpty { phone.settle { answers.contains($0.answer ?? 0) } }
    }
}

extension NSPasteboard {
    /// Marked as confidential, so that clipboard managers leave it out. That comes first: they can look at any moment, and macOS
    /// shows them the parts of an item in this order, one after the other. Returns the count that tells whether it is still there.
    func putPrivately(_ secret: String) -> Int {
        let item = NSPasteboardItem()
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setString(secret, forType: .string)
        let count = clearContents()
        writeObjects([item])
        return count
    }
}
