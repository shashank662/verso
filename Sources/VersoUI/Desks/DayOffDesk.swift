import Foundation
import Observation
import VersoCore

/// Only the dates and the state of the connection go into Settings. A saved address never doubles as permission to sign in elsewhere.
@MainActor @Observable final class DayOffDesk {
    private struct Connection: Codable {
        var address: String
        var last: Date?
        var attempted: Date?
        var mentioned: Date?
        var expired = false
    }
    private static let key = "calendar.portal"
    /// Watch ids start at one. Zero belongs to the iPhone.
    nonisolated static let secret = -1
    private let store: Store, prefs: Preferences, secrets: any Secrets
    @ObservationIgnored var source: (any DayOffSource)?
    @ObservationIgnored var tell: (String) -> Void = { _ in }
    @ObservationIgnored var isHere: () -> Bool = { true }
    @ObservationIgnored var clock: () -> Date = { .now }
    @ObservationIgnored private var work: Task<Void, Never>?
    private var connection: Connection?
    private(set) var busy = false
    private(set) var message = ""
    private(set) var shape = ""
    /// Both Settings and the welcome window can disappear while someone is typing.
    @MainActor @Observable final class Draft {
        var first: Date
        var last: Date
        var title = ""
        var part = DayOff.Part.whole

        init(_ date: Date) { first = date; last = date }
    }
    var day: Draft?
    var input = ""
    var editing = false
    var connected: Bool { connection != nil }
    var expired: Bool { connection?.expired == true }
    func status(at now: Date) -> String {
        if !message.isEmpty { return message }
        if expired { return "Sign in again" }
        guard let last = connection?.last else { return "Holidays and approved leave" }
        if store.calendar.isDate(last, inSameDayAs: now) { return "Connected, looked today" }
        let format = Date.FormatStyle(calendar: store.calendar, timeZone: store.calendar.timeZone).day().month(.abbreviated)
        return "Connected, looked \(last.formatted(format))"
    }
    var valid: Bool { source?.address(input) != nil }

    init(_ store: Store, _ prefs: Preferences, _ secrets: any Secrets) {
        (self.store, self.prefs, self.secrets) = (store, prefs, secrets)
        if let text = store.setting(Self.key), text.utf8.count <= 2048 {
            connection = try? JSONDecoder().decode(Connection.self, from: Data(text.utf8))
        }
    }

    private func save(_ value: Connection?, _ days: CalendarChoices) -> Bool {
        let text = value.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        guard value == nil || text != nil, prefs.saveCalendar(days, togetherWith: [(Self.key, text)]) else {
            message = "The dates couldn’t be saved. Try again."
            return false
        }
        connection = value
        return true
    }

    private func working(_ now: Date) -> Bool {
        let day = Due(now, hasTime: false, calendar: store.calendar)
        return [day, day.adding(days: -1, calendar: store.calendar)].contains {
            prefs.calendarChoices.hours(on: $0, store.calendar)?.contains(now) == true
        }
    }

    /// Use the existing clock and wake notifications. A failed visit counts for today too.
    func next(after now: Date) -> Date {
        guard let connection, !busy, source != nil else { return .distantFuture }
        let calendar = store.calendar
        if !connection.expired, working(now), !alreadyTried(connection, now) {
            return now.addingTimeInterval(15 * 60)
        }
        return prefs.calendarChoices.nextShift(after: now, calendar: calendar) ?? .distantFuture
    }

    private func alreadyTried(_ connection: Connection, _ now: Date) -> Bool {
        guard let tried = connection.attempted else { return false }
        return store.calendar.isDate(tried, inSameDayAs: now)
    }

    func look(present: Bool) {
        guard present, !busy, var current = connection, source != nil else { return }
        let now = clock()
        guard working(now) else { return }
        if current.expired { remind(current, at: now); return }
        guard !alreadyTried(current, now) else { return }
        current.attempted = now
        if save(current, prefs.calendarChoices) { begin(current.address, signingIn: false) }
    }

    func connect() { begin(connection?.address ?? input, signingIn: true) }

    private func begin(_ input: String, signingIn: Bool) {
        guard !busy else { return }
        guard let source, let company = source.address(input) else {
            message = "Disconnect and enter the company address again."
            return
        }
        busy = true
        message = signingIn ? "Sign in on greytHR’s own page." : "Looking at greytHR…"
        shape = ""
        work = Task {
            defer { busy = false; work = nil }
            do {
                let session: [String: String]?
                if signingIn { session = nil }
                else {
                    guard let saved = await Task.detached(priority: .utility, operation: { [secrets] in
                        secrets.headers(for: Self.secret, at: company.absoluteString)
                    }).value else { throw PortalProblem.unavailable }
                    guard !saved.isEmpty else { throw PortalProblem.expired }
                    guard isHere(), working(clock()) else { throw PortalProblem.cancelled }
                    session = saved
                }
                try Task.checkCancellation()
                let report = try await source.read(company, session: session)
                try Task.checkCancellation()
                guard !report.session.isEmpty, report.days.count <= DayOff.limit * 2, report.days.allSatisfy({ $0.source == .greytHR }) else { throw PortalProblem.unavailable }
                let oldest = Due(clock(), hasTime: false, calendar: store.calendar).adding(days: -7, calendar: store.calendar)
                // A crash between the Keychain and SQLite must still leave a way to disconnect. This
                // unfinished connection can never start a background visit, even after a restart.
                let new = connection == nil
                if new, !save(Connection(address: company.absoluteString, expired: true), prefs.calendarChoices) { return }
                guard await keep(report.session, at: company.absoluteString) else {
                    if new, await keep([:], at: company.absoluteString) { _ = save(nil, prefs.calendarChoices) }
                    message = "The Keychain couldn’t save the sign-in. Try again."
                    return
                }
                // Someone may have added a day or dismissed a calendar entry while the Keychain was busy.
                var choices = prefs.calendarChoices
                choices.forgetOldDays(at: clock(), calendar: store.calendar)
                let days = report.updating(choices.daysOff).filter { $0.last >= oldest }
                let fits = choices.replace(.greytHR, with: days)
                guard !Task.isCancelled, fits, save(Connection(address: company.absoluteString, last: clock(), attempted: clock()), choices) else {
                    if new, await keep([:], at: company.absoluteString) { _ = save(nil, prefs.calendarChoices) }
                    if Task.isCancelled { message = "" }
                    else if !fits { message = "The dates couldn’t be saved. There’s room for \(DayOff.limit) days off." }
                    return
                }
                editing = false
                self.input = ""
                message = ""
                if signingIn {
                    let today = Due(clock(), hasTime: false, calendar: store.calendar)
                    let count = choices.daysOff.count { $0.source == .greytHR && $0.last >= today }
                    tell(count == 0 ? "greytHR is connected. No days off coming up." : "greytHR is connected. \(count) \(count == 1 ? "entry" : "entries") under Days off.")
                }
            } catch {
                if Task.isCancelled { message = ""; return }
                switch error as? PortalProblem {
                case .expired:
                    if var current = connection {
                        current.expired = true
                        if save(current, prefs.calendarChoices) { message = ""; remind(current, at: clock()) }
                    } else { message = "The sign-in didn’t finish. Try again." }
                case .cancelled: message = ""
                case .changed(let details): message = "greytHR looks different, so I kept the dates I knew."; shape = details
                default: message = "I couldn’t read \(company.host() ?? "greytHR"). Check the address and your connection, and try again."
                }
            }
        }
    }

    private func remind(_ current: Connection, at now: Date) {
        let fortnight = 14 * 86400.0
        guard isHere(), let last = current.last, now.timeIntervalSince(last) > fortnight,
              now.timeIntervalSince(current.mentioned ?? .distantPast) >= fortnight else { return }
        var updated = current
        updated.mentioned = now
        if save(updated, prefs.calendarChoices) { tell("Sign in to greytHR again in Settings to update your days off.") }
    }

    @concurrent nonisolated private func keep(_ session: [String: String], at address: String) async -> Bool {
        secrets.set(session, for: Self.secret, at: address)
    }

    func finished() async { await work?.value }
    func cancel() { work?.cancel(); source?.cancel() }

    func disconnect() {
        guard let current = connection, !busy else { return }
        busy = true
        message = "Disconnecting…"
        work = Task {
            defer { busy = false; work = nil }
            guard await keep([:], at: current.address) else { message = "The Keychain couldn’t remove the sign-in. Try again."; return }
            var choices = prefs.calendarChoices
            choices.daysOff.removeAll { $0.source == .greytHR }
            if save(nil, choices) { message = ""; shape = ""; input = ""; editing = false }
        }
    }
}
