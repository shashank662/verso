import Foundation
import Testing
@testable import VersoCore

/// A watch that is checked again and again, keeping its state the way the store does.
private struct Bench {
    var watch: Watch
    var now = Date(timeIntervalSince1970: 1_798_000_000)
    var text: String?

    init(_ source: WatchSource, _ rule: WatchRule) { watch = Watch(id: 1, name: "It", source: source, rule: rule) }
    init(_ rule: WatchRule) { self.init(.json(url: "https://x.com", path: "a"), rule) }

    mutating func check(_ result: CheckResult, after seconds: Double = 300) -> AlertDraft? {
        now += seconds
        let (state, alert) = WatchJudge.judge(watch, result, previousText: text, now: now)
        // Every state has to survive being saved and loaded.
        watch.state = try! JSONDecoder().decode(WatchState.self, from: JSONEncoder().encode(state))
        if case .found(let seen) = result { text = seen.value }
        return alert
    }
    mutating func value(_ value: String, after seconds: Double = 300) -> AlertDraft? { check(.found(Finding(value: value, number: Extract.number(in: value))), after: seconds) }
    mutating func titles(_ values: [String]) -> [String?] { values.map { value($0)?.title } }
    mutating func feed(_ ids: [String]) -> AlertDraft? { check(.found(Finding(value: ids.first ?? "", items: ids.map { FeedItem(id: $0, title: "Title \($0)", link: "https://x.com/\($0)") }))) }
}

private let down = CheckResult.down("The server refused the connection")

@Suite struct Thresholds {
    @Test func aLimitThatAlreadyHoldsIsNews() {
        var above = Bench(.above(100)), below = Bench(.below(100)), quiet = Bench(.above(100))
        #expect(above.value("101")?.title == "It is above 100")
        #expect(below.value("99")?.title == "It is below 100")
        #expect(quiet.value("100") == nil)
    }

    @Test func hoveringAlertsOnce() {
        var bench = Bench(.above(100))
        #expect(bench.titles(["99", "100.1", "99.9", "100.2", "99.51", "101", "100"]) == [nil, "It is above 100", nil, nil, nil, nil, nil])
        // Half a percent back, and it may speak again.
        #expect(bench.titles(["99.5", "100", "100.1", "150"]) == [nil, nil, "It is above 100", nil])
        var below = Bench(.below(200))
        #expect(below.titles(["201", "199", "200.9", "199", "201", "199"]) == [nil, "It is below 200", nil, nil, nil, "It is below 200"])
        var negative = Bench(.below(-10))
        #expect(negative.titles(["-9", "-11", "-9.96", "-11", "-9.9", "-11"]) == [nil, "It is below -10", nil, nil, nil, "It is below -10"])
    }

    @Test func saysWhatHappened() {
        var bench = Bench(.price(symbol: "RELIANCE.NS"), .below(1250))
        #expect(bench.value("₹1,262.40") == nil)
        let alert = bench.value("₹1,235.00")
        #expect(alert?.body == "₹1,235.00, was ₹1,262.40 (−2.2%)")
        #expect(alert?.title == "It is below 1,250")
        #expect(alert?.link == "https://finance.yahoo.com/quote/RELIANCE.NS")
    }

    @Test func movesAreMeasuredFromTheLastAlert() {
        var bench = Bench(.moves(percent: 5))
        #expect(bench.titles(["100", "104", "105", "109", "99.75", "95", "90"]) == [nil, nil, "It is up 5.0%", nil, "It is down 5.0%", nil, "It is down 9.8%"])
        var exact = Bench(.moves(percent: 5))    // in binary, 1.155 is a hair less than 5% above 1.1
        #expect(exact.titles(["1.1", "1.155"]) == [nil, "It is up 5.0%"])
        var zero = Bench(.moves(percent: 5))
        #expect(zero.titles(["0", "0", "10", "20"]) == [nil, nil, nil, "It is up 100%"])
        var any = Bench(.moves(percent: 0))
        #expect(any.titles(["10", "10", "11"]) == [nil, nil, "It is up 10%"])
        var negative = Bench(.moves(percent: 10))
        #expect(negative.titles(["-100", "-80"]) == [nil, "It is up 20%"])
    }

    @Test func containsAndLacks() {
        var contains = Bench(.contains("in stock"))
        #expect(contains.titles(["Sold out", "Now In Stock!", "in stock", "sold out", "IN STOCK"]) == [nil, "It now says “in stock”", nil, nil, "It now says “in stock”"])
        var lacks = Bench(.lacks("résumé"))
        #expect(lacks.titles(["my resume", "nothing", "nothing", "Resume", ""]) == [nil, "It no longer says “résumé”", nil, nil, "It no longer says “résumé”"])
        // Tags split "₹1,234.00" into pieces, and pages use curly quotes where a keyboard has straight ones.
        let page = Extract.readableText(html: "<p>Now <b>₹</b><span>1,234</span><span>.00</span> &mdash; it&rsquo;s &ldquo;new&rdquo;</p>")
        for text in ["₹1,234.00", "it's \"new\"", "It’s “new”", "now ₹ 1,234"] {
            var there = Bench(.contains(text)), missing = Bench(.lacks(text))
            #expect(there.value(page) != nil, "\(text) in \(page)")
            #expect(missing.value(page) == nil, "\(text) in \(page)")
        }
        // Patterns are not special, and nothing at all is never missing.
        var odd = Bench(.contains("(a+)+$ [x]"))
        #expect(odd.titles(["aaaa x", "say (a+)+$  [x] now"]) == [nil, "It now says “(a+)+$ [x]”"])
        var blank = Bench(.lacks(" ")), none = Bench(.contains(""))
        #expect(blank.value("abc") == nil && none.value("abc") == nil)
        #expect(bodyAround("needle", in: String(repeating: "hay ", count: 500) + "needle" + String(repeating: " hay", count: 500)).count < 200)
    }
    private func bodyAround(_ text: String, in page: String) -> String { var bench = Bench(.contains(text)); return bench.value(page)?.body ?? "" }
}

@Suite struct Changes {
    @Test func theFirstLookIsSilent() {
        var bench = Bench(.changes)
        #expect(bench.titles(["a", "a", "b", "b", "a"]) == [nil, nil, "It changed", nil, "It changed"])
        var number = Bench(.changes)
        _ = number.value("100")
        let alert = number.value("89")
        #expect(alert?.body == "89, was 100 (−11%)")
        #expect(alert?.details == [Detail("Now", "89"), Detail("Was", "100")])
        var empty = Bench(.command(line: "x", pick: ""), .changes)
        #expect(empty.value("") == nil)
        #expect(empty.value("error")?.body == "error, was nothing")
        #expect(empty.value("")?.body == "nothing, was error")
    }

    /// On a long page only the words that changed are shown, with a few around them.
    @Test func longPagesShowOnlyWhatChanged() {
        let start = (1...300).map { "start\($0)" }.joined(separator: " "), end = (1...300).map { "end\($0)" }.joined(separator: " ")
        func alert(_ old: String, _ new: String) -> (was: String, now: String) {
            var bench = Bench(.page(url: "https://x.com"), .changes)
            _ = bench.value(old)
            let details = bench.value(new)?.details ?? []
            return details.count == 2 ? (details[1].value, details[0].value) : ("", "")
        }
        #expect(alert("\(start) price 100 \(end)", "\(start) price 90 \(end)") == ("…start298 start299 start300 price 100 end1 end2 end3…", "…start298 start299 start300 price 90 end1 end2 end3…"))
        #expect(alert("\(start) \(end)", "\(start) new words \(end)") == ("…start297 start298 start299 start300 end1 end2 end3…", "…start297 start298 start299 start300 new words end1 end2 end3…"))
        #expect(alert("\(start) old", "\(start) new") == ("…start297 start298 start299 start300 old", "…start297 start298 start299 start300 new"))
        #expect(alert("old \(end)", "new \(end)") == ("old end1 end2 end3…", "new end1 end2 end3…"))
        #expect(alert(start, "") == ("", ""), "an empty page is a failed check")
        #expect(alert(start, end).now.count <= 180)
        // One long line without spaces, such as JSON.
        let blob = "{\"list\":[" + (1...200).map { "{\"id\":\($0)}" }.joined(separator: ",") + "],\"price\":100}"
        let json = alert(blob, blob.replacingOccurrences(of: "\"price\":100", with: "\"price\":90"))
        #expect(json.was.contains("100") && json.now.contains("90") && json.now.count < 60, "\(json)")
        let letters = String(repeating: "a", count: 500)
        let word = alert(letters + "b" + letters, letters + "c" + letters)
        #expect(word.was != word.now && word.was.contains("b") && word.now.contains("c"), "\(word)")
    }

    @Test func managesWithoutThePreviousText() {
        var bench = Bench(.page(url: "https://x.com"), .changes)
        let page = "price 100 " + String(repeating: "filler ", count: 200)
        _ = bench.value(page)
        for lost in [nil, ""] as [String?] {
            var copy = bench
            copy.text = lost
            let alert = copy.value(page.replacingOccurrences(of: "100", with: "90"))
            #expect(alert?.details.prefix(2).map { $0.value.prefix(9) } == ["price 90 ", "price 100"])
        }
    }

    @Test func excerptsShowARealDifference() {
        var random = Seeded(6)
        for _ in 0..<300 {
            var words = (0..<random.number(30...200)).map { _ in random.pick(["a", "bb", "ccc", "₹1,234", "🎂", String(repeating: "x", count: 90), "{\"a\":1,\"b\":[1,2,3],\"c\":\"some-long-text-without-spaces\"}"]) }
            let old = words.joined(separator: " ")
            words[random.number(0...words.count - 1)] = "changed\(random.number(1...9))"
            let new = words.joined(separator: " "), excerpt = WatchJudge.change(from: old, to: new)
            #expect(excerpt.new.contains("changed"), "\(excerpt)")
            #expect(excerpt.old != excerpt.new && excerpt.old.count <= 180 && excerpt.new.count <= 180)
        }
    }
}

@Suite struct Outages {
    @Test func oneBlipIsNothing() {
        var bench = Bench(.site(url: "https://x.com"), .outage)
        #expect(bench.value("Up") == nil)
        #expect(bench.check(down) == nil)
        #expect(bench.value("Up") == nil)
        #expect(bench.check(down) == nil)
        #expect(bench.check(.offline) == nil)
        #expect(bench.value("Up") == nil)
    }

    @Test(arguments: [CheckResult.found(Finding(value: "Up, 80 ms")), .same])
    func downOnceAndBackOnce(_ answer: CheckResult) {
        var bench = Bench(.site(url: "https://x.com"), .outage)
        #expect(bench.check(down) == nil)
        let first = bench.check(down)
        #expect((first?.title, first?.body, first?.level, first?.link) == ("It is down", "The server refused the connection", .warning, "https://x.com"))
        #expect(first?.details.isEmpty == true)
        for _ in 0..<20 { #expect(bench.check(down) == nil) }
        let back = bench.check(answer)
        #expect((back?.title, back?.body, back?.level) == ("It is back", "It was down for 1 hr 45 min.", .good))
        #expect(bench.watch.state.failures == 0 && bench.watch.state.problem == nil)
        #expect(bench.check(answer) == nil)
        #expect(bench.check(down) == nil)
        #expect(bench.check(down)?.title == "It is down")
        bench.watch.state.holdsSince = nil
        #expect(bench.check(answer)?.body == "It is answering again.")
    }
}

@Suite struct Failures {
    @Test func areReportedOnceAfterThree() {
        var bench = Bench(.changes)
        _ = bench.value("100")
        #expect(bench.check(down) == nil)
        #expect(bench.check(.unreadable("“a” is not in the response")) == nil)
        let alert = bench.check(down)
        #expect(alert?.title == "Can’t check It")
        #expect(alert?.body == "The server refused the connection. You’ll hear from this watch again once it works.")
        #expect(alert?.details == [Detail("Last good value", "100")])
        #expect(alert?.level == .warning)
        for _ in 0..<10 { #expect(bench.check(down) == nil) }
        #expect(bench.watch.state.value == "100" && bench.watch.state.problemReported)
        // Back to normal without a word, unless something changed meanwhile.
        #expect(bench.value("100") == nil)
        #expect(!bench.watch.state.problemReported && bench.watch.state.failures == 0)
        for _ in 0..<2 { #expect(bench.check(down) == nil) }
        #expect(bench.check(down) != nil)
        #expect(bench.value("90")?.body == "90, was 100 (−10%)")
    }

    @Test func sentencesEndOnce() {
        var bench = Bench(.changes)
        for _ in 0..<2 { _ = bench.check(.down("The operation couldn’t be completed.")) }
        #expect(bench.check(.down("The operation couldn’t be completed."))?.body == "The operation couldn’t be completed. You’ll hear from this watch again once it works.")
    }

    @Test func beingOfflineSaysNothing() {
        for rule in [WatchRule.changes, .above(1), .outage, .everything, .contains("a")] {
            var bench = Bench(rule)
            _ = bench.value("5")
            _ = bench.check(down)
            var before = bench.watch.state
            before.offlineSince = bench.now + 300
            for _ in 0..<10 { #expect(bench.check(.offline) == nil) }
            #expect(bench.watch.state == before)
            _ = bench.check(.same)
            #expect(bench.watch.state.offlineSince == nil)
        }
    }

    @Test(arguments: [WatchRule.above(1), .below(1), .moves(percent: 1)])
    func whatIsNoNumberCountsAsAFailure(_ rule: WatchRule) {
        for (value, reason) in [("N/A", "“N/A” is not a number"), ("", "The answer was empty"), ("1e999", "“1e999” is not a number")] {
            var bench = Bench(rule)
            _ = bench.value("1")
            let good = bench.watch.state
            #expect(bench.value(value) == nil && bench.value(value) == nil)
            let alert = bench.value(value)
            #expect(alert?.title == "Can’t check It")
            #expect(alert?.body.hasPrefix(reason) == true)
            #expect(alert?.details == [Detail("Last good value", "1")])
            #expect((bench.watch.state.value, bench.watch.state.number, bench.watch.state.digest, bench.watch.state.etag) == (good.value, good.number, good.digest, good.etag))
            #expect(bench.value(value) == nil)
        }
        var raw = Bench(rule)
        for number in [Double.infinity, Double.nan, -Double.infinity] { #expect(raw.check(.found(Finding(value: "x", number: number)))?.title == (number == -Double.infinity ? "Can’t check It" : nil)) }
    }

    @Test func anEmptyPageIsAFailure() {
        for rule in [WatchRule.changes, .contains("a"), .lacks("a")] {
            var bench = Bench(.page(url: "https://x.com"), rule)
            _ = bench.value("a page")
            #expect(bench.value("") == nil && bench.value("") == nil)
            #expect(bench.value("")?.body.hasPrefix("The page came back empty.") == true)
            #expect(bench.watch.state.value == "a page")
        }
    }
}

@Suite struct Feeds {
    @Test func onlyNewEntriesAreNews() {
        var bench = Bench(.feed(url: "https://x.com/feed"), .everything)
        #expect(bench.feed(["b", "a"]) == nil)
        #expect(bench.feed(["b", "a"]) == nil)
        let one = bench.feed(["c", "b", "a"])
        #expect((one?.title, one?.body, one?.link) == ("New in It", "Title c", "https://x.com/c"))
        let two = bench.feed(["e", "d", "c"])
        #expect((two?.title, two?.body, two?.link) == ("2 new in It", "Title e\nTitle d", "https://x.com/e"))
        #expect(two?.details == [Detail("New", "Title e"), Detail("New", "Title d")])
        // Old ones that return are not news, nor is an entry listed twice.
        #expect(bench.feed(["a", "b"]) == nil)
        #expect(bench.feed([]) == nil)
        #expect(bench.feed(["f", "f", "a"])?.title == "New in It")
        var fresh = Bench(.feed(url: "x"), .everything)
        #expect(fresh.feed([]) == nil)
        #expect(fresh.feed(["a"])?.title == "New in It")
    }

    @Test func longEntryIDsStaySmallAndOldPostsStayQuiet() throws {
        var bench = Bench(.feed(url: "https://x.com/feed"), .everything)
        let long = String(repeating: "x", count: 1_000_000)
        bench.watch.state.seenItems = ["short", long + "0"]
        func entries(_ ids: [String]) -> CheckResult {
            .found(Finding(value: "Feed", items: ids.map { FeedItem(id: $0, title: "Post", link: nil) }))
        }
        #expect(bench.check(.same) == nil)
        #expect(try JSONEncoder().encode(bench.watch.state).count < 1024)
        #expect(bench.check(entries(["short"])) == nil)
        #expect(bench.check(entries([long + "0", "short"])) == nil)
        for i in 1...5 {
            let result = entries([long + String(i)])
            #expect(bench.check(result) != nil)
            #expect(bench.check(result) == nil)
        }
        #expect(bench.watch.state.seenItems?.contains("short") == true)
        #expect(try JSONEncoder().encode(bench.watch.state).count < 1024)
    }

    /// Some podcasts list every episode they ever made.
    @Test func longFeedsAreRememberedWhole() {
        let ids = (1...1500).map(String.init)
        var bench = Bench(.feed(url: "https://x.com/feed"), .everything)
        for _ in 0..<4 { #expect(bench.feed(ids) == nil) }
        #expect(bench.feed(["new"] + ids)?.title == "New in It")
        #expect(bench.feed(["new"] + ids) == nil)
        #expect(bench.watch.state.seenItems?.count == 1501)
        #expect(bench.feed(Array(ids.prefix(10))) == nil)
        #expect(bench.feed(ids) == nil)
        for i in 1...10 { _ = bench.feed(["fresh-\(i)"] + ids) }
        #expect(bench.watch.state.seenItems?.count == 1501)
        // And short ones don't pile up for ever.
        var short = Bench(.feed(url: "https://x.com/feed"), .everything)
        for i in 0..<100 { _ = short.feed((0..<10).map { "\(i * 10 + $0)" }) }
        #expect(short.watch.state.seenItems?.count == 300)
    }
}

@Suite struct Noise {
    @Test func theSeventhAlertInAnHourIsOnlyListed() {
        var bench = Bench(.changes)
        _ = bench.value("0")
        let alerts = (1...9).map { bench.value("\($0)", after: 60)! }
        #expect(alerts.map(\.silent) == [false, false, false, false, false, false, true, true, true])
        #expect(alerts.map { $0.body.contains("This one is busy") } == [false, false, false, false, false, true, false, false, false])
        // The first one was at 0:60 and now it is 0:540, so there is room again at 0:3660 and not a second before.
        #expect(bench.value("10", after: 3119)?.silent == true)
        #expect(bench.value("11", after: 1)?.silent == false)
        #expect(bench.value("12", after: 1)?.silent == true)
    }

    /// A clock that was wrong and then corrected must not silence a watch until the wrong date comes round.
    @Test func aCorrectedClockDoesNotSilenceForever() {
        var bench = Bench(.changes)
        _ = bench.value("0")
        for i in 1...7 { _ = bench.value("\(i)", after: 1) }
        #expect(bench.value("8", after: -400 * 86400)?.silent == false)
    }

    @Test func slowsDownWhileFailing() {
        var watch = Watch(id: 1, name: "It", source: .page(url: "x"), rule: .changes, every: 300)
        func delay(_ result: CheckResult, _ failures: Int = 1) -> Double { var state = WatchState(); state.failures = failures; return WatchJudge.delay(after: result, for: watch, state: state) }
        #expect(delay(.same, 0) == 300 && delay(.found(Finding(value: "x")), 0) == 300 && delay(.offline) == 60)
        #expect([1, 2, 3, 5, 50].map { delay(down, $0) } == [600, 1200, 2400, 9600, 9600])
        #expect(delay(.unreadable("x"), 2) == 1200)
        // The server may ask for more time, but not for ever.
        #expect(delay(.down("x", retryAfter: 3600)) == 3600 && delay(.down("x", retryAfter: 10)) == 600)
        for silly in [1e12, Double.infinity] { #expect(delay(.down("x", retryAfter: silly)) == 6 * 3600) }
        for silly in [-5, Double.nan, -Double.infinity] { #expect(delay(.down("x", retryAfter: silly)) == 600) }
        watch.every = 86400
        #expect(delay(down, 5) == 86400)
        watch = Watch(id: 1, name: "It", source: .site(url: "x"), rule: .outage, every: 300)
        #expect(delay(down, 1) == 20 && delay(down, 2) == 300 && delay(down, 90) == 300)
        watch.every = 10
        #expect(delay(down, 1) == 10)
    }
}

@Suite struct Simulations {
    private struct Step { var at: Date, result: CheckResult, alert: AlertDraft? }

    /// Hundreds of checks of a flaky source.
    private func run(_ seed: Int, _ rule: WatchRule, _ source: WatchSource = .json(url: "https://x.com", path: "a"), value: (inout Seeded, Int) -> Finding) -> [Step] {
        var random = Seeded(seed), bench = Bench(source, rule), steps: [Step] = [], isFailing = false
        for i in 0..<400 {
            if random.oneIn(isFailing ? 4 : 12) { isFailing.toggle() }
            let failed = random.pick([down, CheckResult.down("Too many requests", retryAfter: 60), .unreadable("Nothing matched")])
            let result = random.oneIn(10) ? CheckResult.offline : isFailing ? failed : i > 0 && random.oneIn(6) ? .same : .found(value(&random, i))
            let alert = bench.check(result, after: Double(random.pick([20, 60, 300, 1200, 7200])))
            steps.append(Step(at: bench.now, result: result, alert: alert))
        }
        return steps
    }

    private func expectOrder(_ steps: [Step], _ comment: Comment) {
        let announced = steps.filter { $0.alert?.silent == false }.map(\.at)
        for (i, first) in announced.enumerated() where i + 6 < announced.count { #expect(announced[i + 6].timeIntervalSince(first) >= 3600, "more than 6 within an hour, \(comment)") }
        // "Can't check" comes with the third failure in a row and never again in that row. Being offline doesn't count either way.
        var failures = 0
        for step in steps {
            switch step.result {
            case .offline: #expect(step.alert == nil, comment)
            case .found, .same: failures = 0
            case .down, .unreadable: failures += 1
            }
            #expect((step.alert?.title == "Can’t check It") == (failures == 3), comment)
            if failures == 3 { failures = 1000 }
        }
    }

    @Test(arguments: 0..<12)
    func changesAreNeverMissedOrRepeated(_ seed: Int) {
        let steps = run(seed, .changes) { random, _ in Finding(value: "v\(random.number(1...3))") }
        expectOrder(steps, "seed \(seed)")
        var last: String?
        for step in steps {
            guard case .found(let seen) = step.result else { continue }
            #expect((step.alert?.title == "It changed") == (last != nil && last != seen.value))
            last = seen.value
        }
    }

    @Test(arguments: 0..<12)
    func limitsAreCrossedOneAtATime(_ seed: Int) {
        for isAbove in [true, false] {
            let steps = run(seed, isAbove ? .above(1000) : .below(1000)) { random, _ in let n = Double(random.number(9900...10100)) / 10; return Finding(value: "\(n)", number: n) }
            expectOrder(steps, "seed \(seed)")
            var isArmed = true
            for step in steps {
                guard case .found(let seen) = step.result, let n = seen.number else { continue }
                let isPast = isAbove ? n > 1000 : n < 1000
                #expect((step.alert != nil) == (isArmed && isPast), "\(n), seed \(seed)")
                if isPast { isArmed = false } else if isAbove ? n <= 995 : n >= 1005 { isArmed = true }
            }
        }
    }

    @Test(arguments: 0..<12)
    func outagesBeginAndEndInTurn(_ seed: Int) {
        // A site either answers or it doesn't, so nothing here is "unreadable".
        var random = Seeded(seed), bench = Bench(.site(url: "https://x.com"), .outage), isDown = false, failures = 0, since = Date.distantPast, announced: [Date] = []
        for i in 0..<400 {
            let result = random.pick([down, down, down, CheckResult.offline, .found(Finding(value: "Up", number: 80)), .same])
            let alert = bench.check(result, after: Double(random.pick([20, 60, 300, 1200])))
            var expected: String?
            switch result {
            case .offline, .unreadable: break
            case .down:
                failures += 1
                if failures >= 2, !isDown { (isDown, since, expected) = (true, bench.now, "It is down") }
            case .found, .same:
                failures = 0
                if isDown { (isDown, expected) = (false, "It is back") }
            }
            #expect(alert?.title == expected, "check \(i), seed \(seed)")
            if expected == "It is back" { #expect(alert?.body.hasPrefix("It was down for \(WatchJudge.duration(bench.now.timeIntervalSince(since)))") == true) }
            if alert?.silent == false { announced.append(bench.now) }
        }
        for (i, first) in announced.enumerated() where i + 6 < announced.count { #expect(announced[i + 6].timeIntervalSince(first) >= 3600) }
    }

    @Test(arguments: 0..<12)
    func everyEntryIsAnnouncedOnce(_ seed: Int) {
        var newest = 20
        let steps = run(seed, .everything, .feed(url: "https://x.com")) { random, _ in
            if random.oneIn(3) { newest += random.number(1...4) }
            return Finding(value: "x", items: ((newest - 19)...newest).reversed().map { FeedItem(id: "\($0)", title: "t\($0)", link: nil) })
        }
        expectOrder(steps, "seed \(seed)")
        var last: Int?, total = 0
        for step in steps {
            guard case .found(let seen) = step.result, let top = seen.items?.first.flatMap({ Int($0.id) }) else { continue }
            let fresh = last.map { top - $0 } ?? 0
            #expect(step.alert?.title == (fresh == 0 ? nil : fresh == 1 ? "New in It" : "\(fresh) new in It"))
            (last, total) = (top, total + fresh)
        }
        #expect(total > 20)
    }

    /// Any result, any rule, any text.
    @Test(arguments: 0..<8)
    func survivesAnything(_ seed: Int) {
        var random = Seeded(seed)
        for _ in 0..<40 {
            let text = Nasty.text(&random, pieces: 0...3), limit = random.pick([0, 1, -1, 1e300, .infinity, .nan, 0.0001] as [Double])
            let rule = random.pick([WatchRule.changes, .above(limit), .below(limit), .moves(percent: limit), .contains(text), .lacks(text), .outage, .everything])
            var bench = Bench(random.pick([WatchSource.page(url: text), .price(symbol: text), .command(line: text, pick: ""), .feed(url: text), .file(path: text, matching: "")]), rule)
            for _ in 0..<25 {
                let value = random.oneIn(4) ? String(repeating: Nasty.text(&random), count: 20) : Nasty.text(&random)
                let items = random.oneIn(3) ? (0..<random.number(0...5)).map { _ in FeedItem(id: random.pick(Nasty.bits), title: value, link: nil) } : nil
                let number = random.pick([nil, 0, 1, -1, 1e308, .infinity, .nan] as [Double?])
                let result = random.pick([CheckResult.found(Finding(value: value, number: number, items: items)), .same, .offline, .down(value, retryAfter: limit), .unreadable(value)])
                let alert = bench.check(result, after: Double(random.pick([-7200, -1, 0, 1, 300, 90_000])))
                #expect(alert.map { !$0.title.isEmpty } ?? true)
                #expect(WatchJudge.delay(after: result, for: bench.watch, state: bench.watch.state).isFinite)
            }
        }
    }
}

@Suite struct Sources {
    @Test func whatEachOneNeeds() {
        let all: [(WatchSource, isInstant: Bool, usesHeaders: Bool, address: String?, link: String?)] = [
            (.price(symbol: "^NSEI"), false, false, "query1.finance.yahoo.com", "https://finance.yahoo.com/quote/%5ENSEI"), (.page(url: "a.com"), false, true, "a.com", "a.com"),
            (.json(url: "a.com", path: "x"), false, true, "a.com", nil),
            (.site(url: "a.com"), false, true, "a.com", "a.com"), (.feed(url: "a.com"), false, true, "a.com", "a.com"), (.command(line: "ls", pick: ""), false, false, nil, nil),
            (.file(path: "/tmp/a b", matching: ""), true, false, nil, "file:///tmp/a%20b"), (.hook(key: "k"), true, false, nil, nil),
        ]
        for (source, isInstant, usesHeaders, address, link) in all { #expect((source.isInstant, source.usesHeaders, source.address, source.link) == (isInstant, usesHeaders, address, link), "\(source)") }
    }
}

@Suite struct WatchWording {
    @Test func numbers() {
        #expect([1_250_000, 0.00042, 0, -10, 1234567.891, 99.5, 1e15].map(WatchJudge.plain) == ["1,250,000", "0.00042", "0", "-10", "1,234,567.891", "99.5", "1,000,000,000,000,000"])
        #expect([2.23, -2.25, 0, 11.4, -110, 9.99].map(WatchJudge.signedPercent) == ["+2.2%", "−2.2%", "+0.0%", "+11%", "−110%", "+10.0%"])
        let times: [Double] = [0, 59, 60, 3599, 3600, 3660, 47 * 3600, 48 * 3600, 10 * 86400, -5]
        #expect(times.map(WatchJudge.duration) == ["1 min", "1 min", "1 min", "59 min", "1 hr", "1 hr 1 min", "47 hr", "2 days", "10 days", "1 min"])
    }

    @Test func clipping() {
        #expect(WatchJudge.clip("hello", to: 5) == "hello" && WatchJudge.clip("hello world", to: 7) == "hello…" && WatchJudge.clip("👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦", to: 2) == "👨‍👩‍👧‍👦…")
        for limit in [-3, 0, 1] { #expect(WatchJudge.clip("hello", to: limit) == "…") }
        #expect(WatchJudge.clip("", to: 0) == "")
    }

    @Test func fingerprints() {
        #expect(WatchJudge.fingerprint("a") == WatchJudge.fingerprint("a") && WatchJudge.fingerprint("a") != WatchJudge.fingerprint("b"))
        #expect(WatchJudge.fingerprint("").count == 24)
    }

    /// What is saved today has to be readable tomorrow.
    @Test func savedWatchesStayReadable() throws {
        func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(type, from: Data(json.utf8)) }
        #expect(try read(WatchSource.self, #"{"price":{"symbol":"BTC-USD"}}"#) == .price(symbol: "BTC-USD"))
        #expect(try read(WatchSource.self, #"{"json":{"url":"https://x.com","path":"a[0]"}}"#) == .json(url: "https://x.com", path: "a[0]"))
        #expect(try read(WatchRule.self, #"{"above":{"_0":100}}"#) == .above(100))
        #expect(try read(WatchRule.self, #"{"moves":{"percent":5}}"#) == .moves(percent: 5))
        #expect(try read(WatchRule.self, #"{"outage":{}}"#) == .outage)
        let state = try read(WatchState.self, #"{"value":"1","number":1,"digest":"d","baseline":1,"holds":true,"holdsSince":0,"failures":2,"problem":"p","problemReported":true,"etag":"e","seenItems":["a"],"fileOffset":3,"fileModified":0,"recentAlerts":[0]}"#)
        #expect(state.failures == 2 && state.seenItems == ["a"] && state.recentAlerts.count == 1)
        for source in [WatchSource.price(symbol: "x"), .page(url: "x"), .json(url: "x", path: "y"), .site(url: "x"), .feed(url: "x"), .command(line: "x", pick: "y"), .file(path: "x", matching: "y"), .hook(key: "x")] {
            #expect(try JSONDecoder().decode(WatchSource.self, from: JSONEncoder().encode(source)) == source)
        }
    }
}
