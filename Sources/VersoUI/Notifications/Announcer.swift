import AppKit
import VersoCore
@preconcurrency import UserNotifications

/// How alerts and reminders reach the user. Tests use a stand-in, since the real one needs an installed app.
@MainActor
protocol Notifier: AnyObject {
    /// What happened to a notification: opened, or one of its buttons pressed.
    var onResponse: (NotificationResponse) -> Void { get set }
    /// Once everything is in its place. A click that started the app is answered then.
    func isReady()
    func isAllowed() async -> Bool?
    /// Asks once. macOS remembers the answer.
    func ask() async -> Bool
    /// `replacing` books everything again, for when the sound changed.
    func plan(_ rings: [PlannedRing], sound: Bool, replacing: Bool)
    /// Whether macOS took this one on. There is a limit to how many it takes, and it can refuse.
    func hasBooked(_ ring: PlannedRing) -> Bool
    /// `refused` is called when macOS will not show it, so that it can be said in another way.
    func post(_ alert: Alert, sound: Bool, refused: @escaping @MainActor () -> Void)
    func post(summary: String, body: String, sound: Bool, refused: @escaping @MainActor () -> Void)
    /// Everything the lock screen should show, without a sound: Verso makes its own. What isn’t in here any more is taken away.
    func showWhileLocked(_ copies: [LockedCopy])
    /// Takes away the shown reminder notifications that are over: the reminder, and when it rang.
    func clearReminders(where isOver: @escaping @MainActor (Int, String) -> Bool)
}

extension Notifier {
    func isReady() {}
}

/// A copy of a speech bubble for the lock screen. The bubble itself is still there after unlocking.
struct LockedCopy: Equatable { let id: UUID, title, body: String }

enum NotificationResponse: Equatable {
    /// `rang` is which ring it was, since a repeating reminder rings again and again.
    case openReminder(Int), finishReminder(Int, rang: String), snoozeReminder(Int, rang: String, minutes: Int)
    case openAlert(Int), openAlerts
}

extension PlannedRing {
    /// The time on the clock when it rings: "2026-12-23T09:00".
    var rang: String { String(format: "%04d-%02d-%02dT%02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0) }
}

extension Reminder {
    /// Whether that ring still means something. A daily reminder that was ticked off is already about tomorrow, and a button on
    /// this morning's notification must not tick tomorrow off as well.
    func isAbout(_ rang: String, calendar: Calendar) -> Bool {
        guard let due else { return snoozedUntil != nil }
        return Due(due.date(calendar: calendar), hasTime: true, calendar: calendar).text <= rang
    }
}

final class SystemNotifier: NSObject, Notifier, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    /// Encrypted data takes a moment to open. What was clicked before that waits.
    private var early: [NotificationResponse]? = []
    var onResponse: (NotificationResponse) -> Void = { _ in }
    func isReady() {
        let waiting = early ?? []
        early = nil
        waiting.forEach(onResponse)
    }
    private func answer(_ response: NotificationResponse) { if early == nil { onResponse(response) } else { early?.append(response) } }
    private static nonisolated let lockedPrefix = "locked-"
    /// What the lock screen should show, by the id of its notification.
    private var locked: [String: LockedCopy] = [:]
    private var planning: Task<Void, Never>?
    /// What macOS has taken on, by the id of the ring. Also the ones that have rung already, for a while.
    private var booked: [String: Date] = [:]

    /// Must exist before the app finishes launching, or a click that started the app is lost.
    override init() {
        super.init()
        center.delegate = self
        Task { await sweepLocked() }
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "reminder", actions: [
                UNNotificationAction(identifier: "done", title: "Done"),
                UNNotificationAction(identifier: "snooze10", title: "Snooze 10 minutes"),
                UNNotificationAction(identifier: "snooze60", title: "Snooze 1 hour"),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: "alert", actions: [], intentIdentifiers: []),
        ])
    }

    /// nil when the user has not been asked yet. Allowed but set to show nothing counts as not allowed: nobody would see them.
    func isAllowed() async -> Bool? {
        let settings = await center.notificationSettings()
        return switch settings.authorizationStatus {
        case .notDetermined: nil
        case .denied: false
        default: settings.alertSetting == .enabled && settings.alertStyle != .none
        }
    }

    func ask() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }

    func hasBooked(_ ring: PlannedRing) -> Bool { booked[ring.id] != nil }

    /// Makes what macOS has scheduled match the plan. Runs one at a time, so quick edits can't overtake each other.
    func plan(_ rings: [PlannedRing], sound: Bool, replacing: Bool) {
        let previous = planning
        planning = Task { [weak self, center] in
            await previous?.value
            let pending = Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("reminder-") })
            let wanted = Set(rings.map(\.id))
            let unwanted = pending.subtracting(wanted), longAgo = Date.now.addingTimeInterval(-86400)
            center.removePendingNotificationRequests(withIdentifiers: Array(unwanted))
            self?.booked = self?.booked.filter { $0.value > longAgo && !unwanted.contains($0.key) } ?? [:]
            for ring in rings {
                // Adding one with the same id swaps it in one step. Taking all of them away first could lose one that rings just then.
                if pending.contains(ring.id), !replacing { self?.booked[ring.id] = ring.date; continue }
                let content = UNMutableNotificationContent()
                content.title = ring.title
                content.body = ring.body
                content.sound = sound ? .default : nil
                content.categoryIdentifier = "reminder"
                content.threadIdentifier = "reminders"
                content.userInfo = ["reminder": ring.reminderID, "rang": ring.rang]
                do {
                    try await center.add(UNNotificationRequest(identifier: ring.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: ring.parts, repeats: false)))
                    self?.booked[ring.id] = ring.date
                } catch { self?.booked[ring.id] = nil }
            }
        }
    }

    private func send(_ request: UNNotificationRequest, refused: @escaping @MainActor () -> Void) {
        Task { [center] in do { try await center.add(request) } catch { refused() } }
    }

    func post(_ alert: Alert, sound: Bool, refused: @escaping @MainActor () -> Void) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        // A notification shows about four lines. The rest is in the app.
        let details = alert.details.filter { !alert.body.contains($0.value) }.prefix(2).map { "\($0.label): \($0.value)" }
        content.body = ([alert.body] + details).filter { !$0.isEmpty }.joined(separator: "\n")
        content.sound = sound ? .default : nil
        content.categoryIdentifier = "alert"
        content.threadIdentifier = alert.watchID.map { "watch-\($0)" } ?? "scripts"
        content.userInfo = ["alert": alert.id]
        send(UNNotificationRequest(identifier: "alert-\(alert.id)", content: content, trigger: nil), refused: refused)
    }

    func post(summary: String, body: String, sound: Bool, refused: @escaping @MainActor () -> Void) {
        let content = UNMutableNotificationContent()
        content.title = summary
        content.body = body
        content.sound = sound ? .default : nil
        content.userInfo = ["alerts": true]
        send(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil), refused: refused)
    }

    func showWhileLocked(_ copies: [LockedCopy]) {
        let before = locked
        locked = Dictionary(copies.map { (Self.lockedPrefix + $0.id.uuidString, $0) }) { $1 }
        guard locked != before else { return }
        let gone = before.keys.filter { locked[$0] == nil }
        center.removePendingNotificationRequests(withIdentifiers: gone)
        center.removeDeliveredNotifications(withIdentifiers: gone)
        for copy in copies {
            let id = Self.lockedPrefix + copy.id.uuidString
            guard before[id] != copy else { continue }
            let content = UNMutableNotificationContent()
            (content.title, content.body) = (copy.title, copy.body)
            // The same id again replaces the words.
            Task { [center] in
                guard locked[id] == copy else { return }
                do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) }
                catch {
                    guard locked[id] == copy else { return }
                    // The next change tries again. Until then rather nothing than the old words.
                    locked[id] = nil
                    center.removeDeliveredNotifications(withIdentifiers: [id])
                }
            }
        }
        // macOS may still have been taking one on when it was called off.
        if !gone.isEmpty { Task { try? await Task.sleep(for: .seconds(2)); await sweepLocked() } }
    }

    /// Takes away whatever shouldn’t be there, also what a Verso left behind that ended while the Mac was locked.
    private func sweepLocked() async {
        let old = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(Self.lockedPrefix) }
        center.removeDeliveredNotifications(withIdentifiers: old.filter { locked[$0] == nil })
    }

    func clearReminders(where isOver: @escaping @MainActor (Int, String) -> Bool) {
        Task { [center] in
            let over = await center.deliveredNotifications().map(\.request).filter { request in
                guard let reminder = request.content.userInfo["reminder"] as? Int, let rang = request.content.userInfo["rang"] as? String else { return false }
                return isOver(reminder, rang)
            }
            if !over.isEmpty { center.removeDeliveredNotifications(withIdentifiers: over.map(\.identifier)) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard !response.notification.request.identifier.hasPrefix(Self.lockedPrefix) else { return }    // unlocking has brought the bubble back
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let result: NotificationResponse
        if let reminder = info["reminder"] as? Int {
            let rang = info["rang"] as? String ?? ""
            switch action {
            case "done": result = .finishReminder(reminder, rang: rang)
            case "snooze10": result = .snoozeReminder(reminder, rang: rang, minutes: 10)
            case "snooze60": result = .snoozeReminder(reminder, rang: rang, minutes: 60)
            case UNNotificationDismissActionIdentifier: return
            default: result = .openReminder(reminder)
            }
        } else if let alert = info["alert"] as? Int { result = .openAlert(alert) } else { result = .openAlerts }
        await MainActor.run { answer(result) }
    }
}
