import Foundation
import Testing
@testable import VersoCore

@Suite("Coming back to work") @MainActor
final class RestTests: HomeTest {
    private actor Line: MailLine {
        var calls = 0
        var slow = true
        func release() { slow = false }
        func look(_ address: String, password: String, picks: MailPicks, known: Set<String>?) async throws(MailTrouble) -> MailLook {
            calls += 1
            while slow && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            let mails = (1...8).map { Mail(id: "\($0)", thread: "\($0)", sender: "Team", subject: "Note \($0)", date: .now) }
            return MailLook(ids: mails.map(\.id), mails: mails)
        }
    }

    @Test func firstLookRetryAndLateAnswer() async throws {
        let store = try openStore(), line = Line(), secrets = MemorySecrets()
        let engine = WatchEngine(store: store, checker: Checker(mail: line), secrets: secrets)
        defer { engine.stop() }
        let source = WatchSource.mail(address: "me@example.com", picks: .init(profile: .work))
        let id = try #require(store.addWatch(name: "Work", source: source, rule: .everything, headerVersion: 1))
        secrets.set(["app-password": "abcdefghijklmnop"], for: id, at: source.address ?? "")
        var off = true
        engine.resting = { $0.source.belongsToWork && off }
        engine.opens = { _ in off ? .now + 3600 : nil }
        engine.returning = { _ in true }
        var counts = [String]()
        engine.welcomeBack = { _, kinds in counts.append(WorkNews.summary(kinds)) }
        engine.start()
        engine.checkAfterSave(id)
        #expect(!engine.isChecking(id))
        var state = WatchState()
        state.seenItems = []; state.failures = 1
        store.record(id, state: state, draft: nil)
        engine.hoursChanged()
        #expect(!engine.isChecking(id))
        off = false; engine.hoursChanged()
        await eventually("starts again") { engine.isChecking(id) }
        try await Task.sleep(for: .milliseconds(250))
        #expect(await line.calls == 1)
        off = true; engine.hoursChanged()
        await line.release()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.alerts.isEmpty && store.watches.first?.state == state && !engine.isChecking(id))
        off = false; engine.hoursChanged()
        await eventually("all eight arrive") { counts.count == 1 }
        #expect(counts == ["8 mails"] && store.alerts.count == 8)
        #expect(try Store(home: home).alerts.count == 8)
        engine.checkNow(id)
        await eventually("the same answer changes nothing") { !engine.isChecking(id) }
        #expect(counts.count == 1 && store.alerts.count == 8)
    }

    @Test func aCheckByHandAnswersQuietly() async throws {
        let store = try openStore(), line = Line(), secrets = MemorySecrets()
        let engine = WatchEngine(store: store, checker: Checker(mail: line), secrets: secrets)
        defer { engine.stop() }
        let source = WatchSource.mail(address: "me@example.com", picks: .init(profile: .work))
        var state = WatchState()
        state.seenItems = []
        let id = try #require(store.addWatch(name: "Work", source: source, rule: .everything, headerVersion: 1, state: state))
        secrets.set(["app-password": "abcdefghijklmnop"], for: id, at: source.address ?? "")
        engine.resting = { _ in true }
        engine.opens = { _ in .now + 3600 }
        engine.announce = { _ in Issue.record("A manual check during leave should stay quiet") }
        engine.welcomeBack = { _, _ in Issue.record("Still on leave") }
        engine.start()
        #expect(!engine.isChecking(id))
        engine.checkNow(id)
        #expect(engine.isChecking(id))
        engine.hoursChanged()
        await line.release()
        await eventually("the manual check finishes") { !engine.isChecking(id) }
        #expect(await line.calls == 1)
        #expect(store.watches.first?.checkedAt != nil && !store.alerts.isEmpty)
        engine.hoursChanged()
        #expect(!engine.isChecking(id))
    }

    @Test func meetingsComeTogether() {
        let meetings = (1...8).map { Wispr.Meeting(id: "\($0)", title: "Team", start: .now, notes: "Plan") }
        var known = WatchState()
        known.seenItems = []
        let usual = Wispr.finding(meetings, stamp: "one", known: known, now: .now)
        #expect(usual.news?.count == 1 && usual.again != nil)
        known.catchingUp = true
        let after = Wispr.finding(meetings, stamp: "two", known: known, now: .now)
        #expect(after.news?.count == 8 && after.again == nil)
    }

    @Test func kinds() {
        let work: [WatchSource] = [.gitlab(server: ""), .github(server: ""), .wispr, .mail(address: "", picks: .init(profile: .work))]
        let others: [WatchSource] = [.mail(address: "", picks: .init(profile: .personal)), .mail(address: "", picks: .init()), .price(symbol: ""), .site(url: ""), .command(line: "", pick: ""), .hook(key: "")]
        #expect(work.allSatisfy(\.belongsToWork) && !others.contains(where: \.belongsToWork))
        #expect(WorkNews.summary(Array(repeating: .pipeline, count: 5) + Array(repeating: .comment, count: 3)) == "5 pipelines, 3 comments")
    }
}
