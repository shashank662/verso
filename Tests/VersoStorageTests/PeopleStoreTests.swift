import Foundation
import Testing
@testable import VersoCore

/// Tasks that have a person, for those who lead a team. It is off until somebody asks for it, and then nothing may show it.
@MainActor @Suite("Tasks with a person")
final class PeopleStoreTests: HomeTest {
    private func openStore(people isOn: Bool) throws -> Store {
        let store = try openStore()
        store.set("tasks.people", isOn ? "1" : "0")
        return store
    }
    private func add(_ title: String, _ person: String = "", labels: [String] = [], to store: Store) throws -> Int {
        try #require(store.addIssue(title: title, project: store.projects[0].id, labels: labels, person: person))
    }
    private func assign(_ person: String, to id: Int, in store: Store) throws {
        var issue = try #require(store.issue(id))
        issue.person = person
        #expect(store.updateIssue(issue))
    }
    private func titles(_ text: String, in store: Store) -> Set<String> {
        let hits = store.search(text)?.issues ?? []
        return Set(store.issues.filter { hits.contains($0.id) }.map(\.title))
    }
    private func finished(_ text: String, in store: Store) -> Set<String> { Set(store.history(search: text).map(\.title)) }

    @Test func offUntilSomebodyChoosesIt() throws {
        let store = try openStore()
        #expect(!store.hasPeople && store.people == [])
        store.set("tasks.people", "1")
        #expect(store.hasPeople)
        #expect(try openStore().hasPeople, "and remembered")
        store.set("tasks.people", "0")
        #expect(!store.hasPeople)
    }

    @Test func whoIsOnATask() throws {
        let store = try openStore(people: true)
        let task = try add("Fix the login", "  anna \n berg ", to: store), other = try add("Write the docs", to: store)
        #expect(store.issue(task)?.person == "Anna Berg" && store.issue(other)?.person == "")
        #expect(store.people == ["Anna Berg"])
        try assign("ben", to: task, in: store)
        #expect(store.issue(task)?.person == "Ben" && store.people == ["Ben"], "whoever has nothing and never had is forgotten")
        try assign("🔥 O'Brien; DROP TABLE issues; --", to: other, in: store)
        #expect(store.issue(other)?.person == "🔥 O'Brien; DROP TABLE issues; --")
        try assign(" \n", to: other, in: store)
        #expect(store.issue(other)?.person == "" && store.people == ["Ben"])
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test func knownIsWhoeverHasOrHadATask() throws {
        let store = try openStore(people: true), other = try #require(store.addProject(name: "Other", key: "OT"))
        let done = try add("one", "Zoe", to: store), deleted = try add("two", "Anna 10", to: store)
        _ = try add("three", "Anna 9", to: store); _ = try add("four", "Anna 9", to: store)
        store.finishIssue(try #require(store.addIssue(title: "five", project: other, person: "Émile")))
        store.addIssue(title: "six", project: other, person: "Never done")
        store.finishIssue(done, now: thisSecond - days(400))
        #expect(store.people == ["Anna 9", "Anna 10", "Émile", "Never done", "Zoe"], "each once, in an order that people expect")
        store.delete(.issue(deleted)); store.deleteProject(other)
        #expect(store.people == ["Anna 9", "Émile", "Zoe"], "what was finished in a project outlives it")
        store.restore(.issue(deleted))
        #expect(store.people.contains("Anna 10"))
        store.removeFromHistory(try #require(store.history(search: "five").first).id)
        #expect(!store.people.contains("Émile"))
        try expectScreenMatchesDisk(store)
    }

    // MARK: Undo

    @Test func aChangeCanBeUndone() throws {
        let store = try openStore(people: true), id = try add("t", "Anna", to: store), before = try #require(store.issue(id))
        for person in ["Ben", ""] {
            try assign(person, to: id, in: store)
            #expect(store.issue(id)?.person == person)
            store.updateIssue(before)
            #expect(store.issue(id) == before && store.people == ["Anna"])
        }
        #expect(store.activity(of: id).map(\.body) == ["Person: Anna", "Person removed", "Person: Ben → Anna", "Person: Anna → Ben", "Created"])
        #expect(store.activity(of: id).map(\.kind) == [.person, .person, .person, .person, .change], "kept apart, so it can be left out")
        store.delete(.issue(id)); store.restore(.issue(id))
        #expect(store.issue(id) == before)
        try expectScreenMatchesDisk(store)
    }

    @Test func undoAfterTickingOffKeepsThePerson() throws {
        let store = try openStore(people: true), id = try add("t", "Anna", to: store), before = try #require(store.issue(id))
        store.finishIssue(id, now: thisSecond)
        #expect(store.history().map(\.person) == ["Anna"] && store.issue(id)?.person == "Anna")
        store.unfinishIssue(before)
        #expect(store.history() == [] && store.issue(id) == before)
        store.finishIssue(id)
        #expect(store.putBack(try #require(store.history().first)) && store.issue(id)?.person == "Anna")
        try expectScreenMatchesDisk(store)
    }

    // MARK: Finished

    @Test func theHistoryKnowsWhoHadIt() throws {
        let store = try openStore(people: true), id = try add("Fix the login", "Anna", to: store), nobody = try add("Buy paper", to: store)
        store.finishIssue(nobody, now: thisSecond - 2); store.finishIssue(id, now: thisSecond - 1)
        store.finishIdea(try #require(store.addIdea("An idea of @anna")), now: thisSecond)
        #expect(store.history().map(\.person) == ["", "Anna", ""])
        let version = store.historyVersion
        try assign("Ben", to: id, in: store)
        #expect(store.history(kind: .issue).map(\.person) == ["Ben", ""] && store.historyVersion > version)
        #expect(store.issue(id)?.completedAt == thisSecond - 1, "that does not finish it again")
        #expect(try openStore().history().map(\.person) == ["", "Ben", ""])
        try expectScreenMatchesDisk(store)
    }

    /// Otherwise there would be two of them from then on, and no way to put it right in what is finished.
    @Test func aCorrectedNameIsRightEverywhere() throws {
        let store = try openStore(people: true)
        let one = try add("one", "mcdonald", to: store), two = try add("two", "Mcdonald", to: store), three = try add("three", "Anna", to: store), done = try add("four", "Mcdonald", to: store)
        store.finishIssue(done)
        let before = try #require(store.issue(one)), version = store.historyVersion
        #expect(store.people == ["Anna", "Mcdonald"])
        try assign("McDonald", to: one, in: store)
        #expect(store.people == ["Anna", "McDonald"] && store.issue(two)?.person == "McDonald" && store.issue(three)?.person == "Anna")
        #expect(store.history().map(\.person) == ["McDonald"] && store.historyVersion > version)
        try expectScreenMatchesDisk(store)
        store.updateIssue(before)
        #expect(store.people == ["Anna", "Mcdonald"] && store.issue(two)?.person == "Mcdonald", "and Undo takes all of it back")
        try assign("Ben", to: one, in: store)
        #expect(store.issue(two)?.person == "Mcdonald", "somebody else only takes over this one")
        try expectScreenMatchesDisk(store)
    }

    // MARK: Search

    @Test func aTaskIsFoundByItsPerson() throws {
        let store = try openStore(people: true)
        _ = try add("Fix the login", "Anna Berg", labels: ["web"], to: store); _ = try add("Write the docs", "José Ruiz", to: store); _ = try add("Ask Anna for a date", to: store)
        store.finishIssue(try add("Old login page", "Anna Berg", to: store)); store.finishIssue(try add("Old docs", "José Ruiz", to: store))
        let all: Set = ["Fix the login", "Old login page"]
        for text in ["berg", "BER", "anna berg", "berg anna", "@anna_berg", "ann ber"] { #expect(titles(text, in: store) == all, "\(text)") }
        #expect(titles("anna", in: store) == all.union(["Ask Anna for a date"]), "together with those that only mention her")
        #expect(titles("jose", in: store) == ["Write the docs", "Old docs"] && titles("Ruiz josé doc", in: store) == ["Write the docs", "Old docs"])
        #expect(titles("anna login fix", in: store) == ["Fix the login"] && titles("web berg", in: store) == ["Fix the login"], "with other words and labels")
        #expect(titles("ME-1 anna", in: store) == ["Fix the login"] && titles("1 berg", in: store) == ["Fix the login"], "and by the key")
        #expect(titles("anna docs", in: store) == [] && titles("erg", in: store) == [])
        #expect(finished("berg", in: store) == ["Old login page"] && finished("old jos", in: store) == ["Old docs"] && finished("anna docs", in: store) == [] && finished("old", in: store) == ["Old login page", "Old docs"])
        #expect(store.history(labels: ["web"], search: "anna") == [] && store.history(kind: .idea, search: "anna") == [], "everything else that was chosen still counts")
        // Whoever takes over is found right away.
        try assign("Ben", to: 1, in: store)
        #expect(titles("berg", in: store) == ["Old login page"] && titles("ben", in: store) == ["Fix the login"])

        store.set("tasks.people", "0")
        #expect(titles("berg", in: store) == [] && titles("anna", in: store) == ["Ask Anna for a date"] && finished("berg", in: store) == [] && finished("anna", in: store) == [], "off, nothing gives it away")
    }

    /// A page with everybody's name in it must not be tried in every combination.
    @Test func aSearchForEverybodyStaysQuick() throws {
        let store = try openStore(people: true), names = (0..<60).map { "Name\($0) Family\($0)" }
        for (i, name) in names.enumerated() { _ = try add("Task \(i)", name, to: store) }
        // Its own time, not that of whatever else this Mac is doing.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        do {
            #expect(store.search(names.joined(separator: " "))?.issues == [])
            #expect(store.history(search: names.joined(separator: " ") + " " + (0..<1500).map { "word\($0)" }.joined(separator: " ")) == [])
        }
        let time = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
        #expect(time < 5 * slowness, "\(time) s")
    }

    // MARK: Off

    @Test func switchedOffEverythingIsAsBeforeAndComesBackLater() throws {
        let store = try openStore(people: false)
        #expect(store.receive(InboxEvent(type: .task, title: "Fix the login @anna !high")).stored)
        #expect(store.issues.map(\.title) == ["Fix the login @anna"] && store.issues[0].person == "" && store.issues[0].priority == .high)

        store.set("tasks.people", "1")
        #expect(store.receive(InboxEvent(type: .task, title: "Fix the logout @anna !high")).stored)
        #expect(store.issues[0].title == "Fix the logout" && store.issues[0].person == "Anna" && store.issues[0].priority == .high)
        #expect(store.receive(InboxEvent(type: .task, title: "@ANNA bug: page is blank by tomorrow")).stored)
        #expect(store.issues[0].title == "Page is blank" && store.issues[0].person == "Anna" && store.issues[0].kind == .bug && store.issues[0].due != nil)

        // Off once more: edited, moved, finished and undone, and still hers.
        store.set("tasks.people", "0")
        var issue = store.issues[0]
        (issue.title, issue.priority) = ("Page is white", .urgent)
        store.updateIssue(issue)
        store.finishIssue(issue.id)
        #expect(store.receive(InboxEvent(type: .task, title: "@anna")).stored && store.issues.contains { $0.title == "@anna" && $0.person == "" })
        store.set("tasks.people", "1")
        #expect(store.issue(issue.id)?.person == "Anna" && store.history().map(\.person) == ["Anna"] && store.people == ["Anna"])
        #expect(!store.activity(of: issue.id).contains { $0.kind == .person })
        #expect(store.problem == nil)
        try expectScreenMatchesDisk(store)
    }

    @Test(arguments: [true, false])
    func theCommandHandsItOn(_ isOn: Bool) throws {
        let store = try openStore(people: isOn)
        for arguments in [["task", "Fix the login @anna"], ["task", "Write", "the", "docs", "@\"Ben Okafor\"", "by", "friday"], ["idea", "Ask @anna"], ["remind", "call @anna tomorrow"]] {
            #expect(try launch(versoCommand(), arguments, environment: ["VERSO_HOME": home.root.path]).status == 0)
        }
        Inbox.drain(home.inbox) { store.receive($0).stored }
        #expect(store.issues.map(\.title) == (isOn ? ["Write the docs", "Fix the login"] : ["Write the docs @\"Ben Okafor\"", "Fix the login @anna"]))
        #expect(store.issues.map(\.person) == (isOn ? ["Ben Okafor", "Anna"] : ["", ""]) && store.issues[0].due != nil)
        #expect(store.ideas.map(\.body) == ["Ask @anna"] && store.reminders.map(\.title) == ["Call @anna"], "only tasks have somebody")
        #expect(try !launch(versoCommand(), ["help"]).out.contains("@"), "the command can’t know whether it is on, so it doesn’t mention it")
        try expectScreenMatchesDisk(store)
    }

    // MARK: From a meeting

    @Test(arguments: [true, false])
    func onlyWhatIsForSomebodyElseGetsAPerson(_ isOn: Bool) throws {
        let store = try openStore(people: isOn), project = store.projects[0].id
        _ = try add("Known already", "Ada Lovelace", to: store)
        let todos = [Todo("Mine", whose: .mine, who: "You"), Todo("Mine as well", whose: .mine, who: "Ada Lovelace and You"), Todo("Hers", whose: .others, who: "Ada Lovelace"), Todo("By the first name", whose: .others, who: "Ada"),
                     Todo("Somebody new", whose: .others, who: "Grace Hopper"), Todo("Theirs", whose: .others, who: "Ada Lovelace and Grace Hopper"), Todo("Half known", whose: .others, who: "Ada Lovelace and Speaker 3"),
                     Todo("Whose?", whose: .unclear, who: "Speaker 2"), Todo("Nobody’s", whose: .unclear)]
        let id = try #require(store.addWatch(name: "Wispr Flow", source: .wispr, rule: .everything))
        let alert = try #require(store.record(id, state: WatchState(), draft: AlertDraft(title: "Notes are ready: Weekly", body: "", todos: todos), now: thisSecond))
        let tasks = try #require(store.addTasks(from: alert.id, Array(todos.indices), project: project))
        let people = tasks.map { store.issue($0)?.person ?? "?" }
        #expect(people == (isOn ? ["", "", "Ada Lovelace", "Ada Lovelace", "Grace Hopper", "", "", "", ""] : Array(repeating: "", count: 9)), "\(people)")
        #expect(store.issue(tasks[5])?.details.hasPrefix("For Ada Lovelace and Grace Hopper.") == true && store.issue(tasks[2])?.details.hasPrefix("For Ada Lovelace.") == true, "the notes say it either way")
        store.takeBack(tasks, from: alert.id)
        #expect(store.people == ["Ada Lovelace"])
        try expectScreenMatchesDisk(store)
    }

    // MARK: Older data

    /// From a version in which tasks had no person, with tasks in every state.
    @Test func anOlderDatabaseIsBroughtUpToDate() throws {
        let before = try #require(Schema.migrations.firstIndex { $0.contains("ADD COLUMN person") }), old = thisSecond - days(300)
        do {
            let db = try Database(path: home.database.path)
            for step in Schema.migrations[..<before] { try db.execute(step) }
            try db.execute("""
                PRAGMA user_version = \(before);
                INSERT INTO projects (key, name, next_number) VALUES ('ME', 'Personal', 6);
                INSERT INTO columns (project_id, name, position, is_done) VALUES (1, 'To do', 0, 0), (1, 'Done', 1, 1);
                """)
            func task(_ number: Int, _ title: String, _ details: String, _ labels: String, done: Date? = nil, deleted: Date? = nil) throws {
                let id = try db.insert("""
                    INSERT INTO issues (project_id, number, title, details, kind, priority, column_id, position, labels, due, created_at, completed_at) VALUES (1, ?, ?, ?, 'bug', 2, ?, ?, ?, '2027-01-02', ?, ?)
                    """, number, title, details, done == nil ? 1 : 2, Double(number), labels, old, done)
                if let deleted { try db.run("UPDATE issues SET deleted_at = ? WHERE id = ?", deleted, id) }
                try db.run("INSERT INTO activity (issue_id, kind, body, created_at) VALUES (?, 'change', 'Created', ?)", id, old)
                try db.run("INSERT INTO steps (issue_id, title, done) VALUES (?, 'A step', 1)", id)
                guard let done else { return }
                try db.run("INSERT INTO history (kind, item_id, title, tag, labels, origin, created_at, done_at) VALUES ('issue', ?, ?, ?, ?, '1', ?, ?)", id, title, "ME-\(number)", labels, old, done)
            }
            try task(1, "Feed the walrus", "Twice a day", "zoo"); try task(2, "Brush the walrus", "", "", done: thisSecond - days(2)); try task(3, "Weigh the walrus", "", "zoo", done: thisSecond - days(200))
            try db.run("INSERT INTO activity (issue_id, kind, body, created_at) VALUES (3, 'comment', 'Antarctica', ?)", old)
            try task(4, "Sell the walrus", "", "", deleted: thisSecond - days(3)); try task(5, "Café @anna", "", "")
            try db.run("INSERT INTO history (kind, item_id, title, tag, created_at, done_at) VALUES ('idea', 7, 'A second walrus', '', ?, ?)", old, thisSecond - days(5))
            try db.run("INSERT INTO ideas (kind, body, created_at) VALUES ('text', 'A third walrus', ?)", old)
            try db.run("INSERT INTO reminders (title, notes, created_at) VALUES ('Walrus day', '', ?)", old)
        }
        let store = try openStore()
        #expect(store.recoveryNote == nil && store.db.version == Schema.migrations.count && home.backupFiles().count == 1, "with a backup from before")
        #expect(!store.hasPeople && store.people == [])
        #expect(store.search("step")?.issues == [1, 2, 3, 5], "every task has a step, but the fourth was deleted")
        #expect(store.history(search: "step antarctica").map(\.itemID) == [3])
        #expect(store.issues.map(\.title) == ["Feed the walrus", "Brush the walrus", "Café @anna"] && store.issues.allSatisfy { $0.person == "" && $0.kind == .bug && $0.priority == .high && $0.stepsDone == 1 })
        #expect(store.issues[0].details == "Twice a day" && store.issues[0].labels == ["zoo"] && store.issues[0].due == Due(year: 2027, month: 1, day: 2) && store.issues[0].createdAt == old)
        #expect(store.history().map(\.title) == ["Brush the walrus", "A second walrus", "Weigh the walrus"] && store.history().allSatisfy { $0.person == "" } && store.history().map(\.tag) == ["ME-2", "", "ME-3"])

        for isOn in [false, true] {
            store.set("tasks.people", isOn ? "1" : "0")
            #expect(store.search("walrus").map { [$0.ideas.count, $0.issues.count, $0.reminders.count] } == [1, 3, 1], "everything is still found")
            #expect(titles("twice", in: store) == ["Feed the walrus"] && titles("zoo", in: store) == ["Feed the walrus"] && titles("cafe", in: store) == ["Café @anna"] && titles("ME-2", in: store) == ["Brush the walrus"])
            #expect(finished("walrus", in: store) == ["Brush the walrus", "A second walrus", "Weigh the walrus"] && finished("zoo", in: store) == ["Weigh the walrus"])
        }
        // Each of them can have somebody now, whatever state it is in.
        for id in 1...3 { try assign("Anna", to: id, in: store) }
        #expect(titles("anna", in: store) == ["Feed the walrus", "Brush the walrus", "Café @anna"] && finished("anna", in: store) == ["Brush the walrus", "Weigh the walrus"])
        #expect(titles("walrus feed", in: store) == ["Feed the walrus"], "and is still found by its own words")
        store.restore(.issue(4))
        #expect(store.issue(4)?.person == "" && titles("sell", in: store) == ["Sell the walrus"])
        #expect(store.putBack(try #require(store.history(search: "weigh").first)) && store.issue(3)?.person == "Anna")
        #expect(store.problem == nil)
        try store.db.checkHealth()
        try expectScreenMatchesDisk(store)
        #expect(home.backupFiles().count == 1, "that was only once")
    }

    @Test func aFailedChangeLeavesEverythingAsItWas() throws {
        let store = try openStore(people: true), id = try add("t", "Mcdonald", to: store)
        _ = try add("u", "Mcdonald", to: store); store.finishIssue(try add("v", "Mcdonald", to: store))
        for failing in ["INSERT ON activity", "UPDATE OF person ON history"] {
            try store.db.execute("CREATE TRIGGER broken BEFORE \(failing) BEGIN SELECT RAISE(ABORT, 'broken on purpose'); END")
            var issue = try #require(store.issue(id))
            issue.person = "McDonald"
            #expect(!store.updateIssue(issue) && store.problem != nil)
            #expect(store.issues.allSatisfy { $0.person == "Mcdonald" } && store.history().map(\.person) == ["Mcdonald"] && store.people == ["Mcdonald"], "not half of it")
            try store.db.execute("DROP TRIGGER broken")
            store.problem = nil
            try expectScreenMatchesDisk(store)
        }
    }

    /// Listing everybody happens after every change to a task, so it must not read all of them.
    @Test func everybodyIsListedFromAnIndex() throws {
        let store = try openStore()
        let plan = try store.db.query("EXPLAIN QUERY PLAN SELECT person FROM issues WHERE person <> '' AND deleted_at IS NULL UNION SELECT person FROM history WHERE person <> ''") { $0.text(3) }
        #expect(plan.contains { $0.contains("COVERING INDEX issues_by_person") } && plan.contains { $0.contains("COVERING INDEX history_by_person") }, "\(plan)")
    }
}
