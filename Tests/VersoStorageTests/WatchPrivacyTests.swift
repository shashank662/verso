import Testing
@testable import VersoCore

@MainActor @Suite("Unreadable watches")
final class WatchPrivacyTests: HomeTest {
    @Test func aWatchThatCannotBeReadIsSaid() throws {
        let store = try openStore()
        let id = try #require(store.addWatch(name: "Server", source: .site(url: "https://example.com"), rule: .outage))
        try store.db.run("UPDATE watches SET source = '{\"satellite\":{}}' WHERE id = ?", id)
        let again = try openStore()
        #expect(again.watches.isEmpty && again.problem != nil)
        again.problem = nil
        try again.reloadAll()
        #expect(again.problem == nil)
        #expect(try again.db.first("SELECT source FROM watches WHERE id = ?", id) { $0.text(0) } == #"{"satellite":{}}"#)
    }

    @Test func aDamagedWatchCannotMakeItsAlertsPublic() throws {
        let store = try openStore()
        let id = try #require(store.addWatch(name: "Private", source: .hook(key: "private"), rule: .everything))
        let other = try #require(store.addWatch(name: "Public", source: .hook(key: "public"), rule: .everything))
        let hidden = try #require(store.record(id, state: WatchState(), draft: AlertDraft(title: "Hidden", body: "")))
        let visible = try #require(store.record(other, state: WatchState(), draft: AlertDraft(title: "Visible", body: "")))
        let rule = try #require(try store.db.first("SELECT rule FROM watches WHERE id = ?", id) { $0.text(0) })
        try store.db.run("UPDATE watches SET rule = 'broken' WHERE id = ?", id)
        try store.reloadAll()
        #expect(store.watches.map(\.id) == [other])
        #expect(store.alerts.map(\.id) == [visible.id])
        store.markAlertsSeen()
        store.clearAlerts()
        try store.db.run("UPDATE watches SET rule = ? WHERE id = ?", rule, id)
        try store.reloadAll()
        #expect(store.alerts.map(\.id) == [hidden.id])
        #expect(store.alerts.first?.seen == false)
    }
}
