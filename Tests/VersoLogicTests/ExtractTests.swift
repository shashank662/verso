import Foundation
import Testing
@testable import VersoCore

@Suite struct Numbers {
    @Test(arguments: [
        ("₹1,23,456.50", 123456.5), ("$1,234,567.89", 1234567.89), ("-3.2%", -3.2), ("−4", -4), ("1e5", 100_000), ("1.5E-3", 0.0015), ("2e+22", 2e22), ("42", 42), ("0", 0), ("007", 7), ("1,234", 1234),
        (".5", 0.5), ("$.50", 0.5), ("-.5", -0.5), ("Rs.500", 500), ("Rs. 1,250.00", 1250), ("wait...5", 5), ("5.", 5), ("5...", 5), ("1.2.3", 1.2),
        ("-₹500", -500), ("₹-500", -500), ("-$3.20", -3.2), ("-Rs.500", -500), ("(-7)", -7), ("Temp:-5°", -5), ("covid-19", 19), ("10-5", 10), ("Gold - 75,000", 75000), ("- 5 apples", 5),
        ("BTC-USD 65,000.1", 65000.1),
        ("1,2,3", 1), ("10,5", 10), ("1, 2", 1), ("12,34,56,789", 123456789), ("2026-12-24", 2026), ("3em", 3), ("5e", 5), ("१२३ and 45", 45), ("5️⃣ stars", 5), ("Up, 80 ms", 80), ("a1b2", 1),
        ("12345678901234567890", 1.2345678901234567e19),
    ])
    func theFirstOne(_ text: String, _ number: Double) { #expect(Extract.number(in: text) == number) }

    @Test(arguments: ["", "none", "N/A", "-", ".", "१२३", "½", "1e999", "-1e999", "∞", "NaN", "inf", "null"])
    func noneAtAll(_ text: String) { #expect(Extract.number(in: text) == nil) }
}

@Suite struct JSONPaths {
    private let document = Data(#"""
        {"data":{"items":[{"price":1.10,"name":"a"},{"price":2,"tags":["x","y"]}],"count":2},"$id":7,"odd.key":1,"it's":2,"say \"hi\"":3,"both\"'":4,"":5,"]":6,"back\\slash":7,"\\":8,"a b":9,"length":10,
         "big":12345678901234567890,"huge":1e+22,"small":0.00042,"yes":true,"no":false,"nothing":null,"text":"₹1,234 \/ é \u0905","empty":[],"none":{},"जय":11,"emoji🎂":12,"\u0301x":13,"\u0600":14}
        """#.utf8)

    private func read(_ path: String) -> String? { try? Extract.value(at: path, in: document).get() }

    @Test(arguments: [
        ("data.items[0].price", "1.1"), ("$.data.items[-1].price", "2"), ("$data.count", nil), ("data[\"items\"][1]['tags'][0]", "x"), ("data.items[ 1 ].tags[-2]", "x"), ("data.items.length", "2"),
        ("data.items[1].tags.length", "2"),
        ("$['odd.key']", "1"), ("[\"odd.key\"]", "1"), ("odd.key", nil), ("$id", "7"), ("$.$id", "7"), ("[\"it's\"]", "2"), ("['it\\'s']", "2"), ("[\"say \\\"hi\\\"\"]", "3"), ("['both\"\\'']", "4"),
        ("[\"\"]", "5"), ("[\"]\"]", "6"),
        ("[\"back\\\\slash\"]", "7"), ("[\"back\\slash\"]", "7"), ("[\"\\\\\"]", "8"), ("a b", "9"), ("length", "10"), ("empty.length", "0"), ("none.length", nil), ("text.length", nil), ("data.items.length.x", nil),
        ("big", "12345678901234567890"), ("huge", "1e+22"), ("small", "0.00042"), ("yes", "true"), ("no", "false"), ("nothing", "null"), ("nothing.x", nil), ("text", "₹1,234 / é अ"), ("empty", "[]"), ("none", "{}"),
        ("जय", "11"), ("emoji🎂", "12"),
        ("data.items", #"[{"name":"a","price":1.1},{"price":2,"tags":["x","y"]}]"#), ("  data.count  ", "2"), (".data.count", "2"),
        ("missing", nil), ("data.missing.deeper", nil), ("data.items[2]", nil), ("data.items[-3]", nil), ("data.items[9223372036854775807]", nil), ("data.items[-9223372036854775808]", nil), ("data[0]", nil),
        ("data.items.price", nil),
    ] as [(String, String?)])
    func leadToAValue(_ path: String, _ value: String?) { #expect(read(path) == value) }

    @Test(arguments: ["a.", "a[", "a[]", "a[x]", "a[1", "a[1.5]", "a[\"x]", "a['x\"]", "a[\"x\"", "a[\"x\"y]", "[99999999999999999999]", "a[0]."])
    func thatAreNotPaths(_ path: String) {
        #expect(Extract.parts(of: path) == nil)
        #expect(Extract.value(at: path, in: document) == .failure(CheckProblem("“\(path)” isn’t a valid path")))
    }

    @Test func otherDocuments() {
        #expect(Extract.value(at: "", in: Data("5".utf8)) == .success("5"))
        #expect(Extract.value(at: "$", in: Data("\"x\"".utf8)) == .success("x"))
        #expect(Extract.value(at: "[1]", in: Data("[1,[2]]".utf8)) == .success("[2]"))
        #expect(Extract.value(at: "length", in: Data("[1,2]".utf8)) == .success("2"))
        #expect(Extract.value(at: "a", in: Data([0xEF, 0xBB, 0xBF]) + Data(#"{"a":1}"#.utf8)) == .success("1"))
        #expect(Extract.value(at: "a", in: Data(#"{"a":"q\"\\\n\u0001"}"#.utf8)) == .success("q\"\\\n\u{1}"))
        for text in ["", " ", "<html>", "{", "{\"a\":1", "[1,]x", "nope", "{\"a\":1e999}", String(repeating: "[", count: 100_000)] {
            #expect(Extract.value(at: "a", in: Data(text.utf8)) == .failure(CheckProblem("The response isn’t JSON")), "\(text.prefix(20))")
            #expect(Extract.leaves(in: Data(text.utf8)).isEmpty)
        }
        #expect(Extract.value(at: "a", in: Data([0xFF, 0xFE, 0x00])) == .failure(CheckProblem("The response isn’t JSON")))
    }

    @Test func aWideObjectStopsAfterTheFirstChoices() {
        let data = Data(("{" + (1...110_000).map { "\"name\($0)\":\($0)" }.joined(separator: ",") + "}").utf8)
        let elapsed = ContinuousClock().measure {
            let leaves = Extract.leaves(in: data)
            #expect(leaves.count == 400 && Set(leaves.map(\.path)).count == 400)
        }
        // Leave room for simultaneous tests on a busy Mac.
        #expect(elapsed < .seconds(1 * slowness), "\(elapsed)")
        if ProcessInfo.processInfo.environment["SHOW_TIMES"] != nil { print("Wide object", elapsed) }
    }

    @Test func everyLeafLeadsBack() {
        let leaves = Extract.leaves(in: document)
        #expect(leaves.count == 31)
        #expect(leaves.contains(Extract.Leaf(path: "data.items[0].price", value: "1.1")) && leaves.contains(Extract.Leaf(path: "data.items.length", value: "2")))
        for leaf in leaves { #expect(read(leaf.path) == leaf.value, "\(leaf.path)") }
        #expect(Set(leaves.map(\.id)).count == leaves.count)
        #expect(Extract.leaves(in: Data("5".utf8)) == [Extract.Leaf(path: "", value: "5")])
        #expect(Extract.leaves(in: Data("[1,2]".utf8)).map(\.path) == ["[0]", "[1]"])
        #expect(Extract.leaves(in: document, limit: 3).count == 3 && Extract.leaves(in: document, limit: 0).isEmpty)
        #expect(Extract.leaves(in: Data("[\((1...100).map(String.init).joined(separator: ","))]".utf8)).count == 20)
    }

    /// Random documents with the worst keys there are.
    @Test(arguments: 0..<8)
    func everyLeafOfAnythingLeadsBack(_ seed: Int) throws {
        var random = Seeded(seed)
        func node(_ depth: Int) -> Any {
            switch random.number(0...(depth > 3 ? 3 : 6)) {
            case 0: return random.number(-1000...1000)
            case 1: return Nasty.text(&random, pieces: 0...2)
            case 2: return NSNull()
            case 3: return random.oneIn(2)
            case 4: return (0..<random.number(0...4)).map { _ in node(depth + 1) }
            default: return Dictionary((0..<random.number(0...5)).map { _ in (random.oneIn(3) ? "key\(random.number(1...9))" : Nasty.text(&random, pieces: 0...2), node(depth + 1)) }) { a, _ in a }
            }
        }
        for _ in 0..<120 {
            let data = try JSONSerialization.data(withJSONObject: node(0), options: .fragmentsAllowed)
            for leaf in Extract.leaves(in: data) {
                let value = try? Extract.value(at: leaf.path, in: data).get()
                #expect(value.map { WatchJudge.clip($0, to: 120) } == leaf.value, "\(leaf.path.debugDescription) in \(String(decoding: data, as: UTF8.self))")
            }
            // What is shown for a whole object is itself JSON, and says the same.
            if let whole = try? Extract.value(at: "", in: data).get(), let first = data.first, first == UInt8(ascii: "{") || first == UInt8(ascii: "[") {
                let (a, b) = (try JSONSerialization.jsonObject(with: data) as? NSObject, try JSONSerialization.jsonObject(with: Data(whole.utf8)) as? NSObject)
                #expect(a == b)
            }
        }
    }
}

@Suite struct Pages {
    @Test(arguments: [
        ("<html><head><title>Shop</title><meta name=x content=y></head><body><h1>Hello</h1><p>world</p></body></html>", "Shop Hello world"),
        // Leaving out </head>, </p> and </body> is allowed, and common.
        ("<html><head><title>Shop</title><body><p>one<p>two<br>three", "Shop one two three"),
        ("<HTML><HEAD><TITLE>Shop</TITLE><STYLE>p{}</STYLE></HEAD><BODY>Hello<SCRIPT>x()</SCRIPT></BODY></HTML>", "Shop Hello"),
        ("a < b and c > d", "a < b and c > d"), ("1<2 <3 x <- y", "1<2 <3 x <- y"), ("a <", "a <"), ("価格<税込>", "価格<税込>"),
        ("x<!-- secret > <b> -->y", "xy"), ("x<!-- never closed", "x"), ("x<!-->y", "xy"), ("<!DOCTYPE html><?xml version=\"1.0\"?>x", "x"),
        ("a<script>if (a < b && c > d) { '<b>' }</script>b", "a b"), ("a<script src=x></script >b", "a b"), ("a<script>never closed", "a"), ("a<style>p > a {}</style>b", "a b"),
        ("a<noscript>turn it on</noscript>b", "a b"),
        ("a<svg><path d='M0'/><text>no</text></svg>b", "a b"), ("a<svg class=\"i\"/>b<svg/>c", "a b c"), ("a<svg><path>b", "a b"), ("a<template><p>x</p></template>b", "a b"),
        ("<header>top</header><styled-box>in</styled-box>", "top in"),
        ("<a title=\"a > b\" href='x'>link</a>", "link"), ("<div data-x='{\"html\":\"<b>no</b>\"}'>yes</div>", "yes"), ("<a href=\"x>text</a> more", "text more"), ("<p class=it's>text</p>", "text"),
        ("<a href = \"a>b\">x</a>", "x"), ("text <a href=", "text"),
        ("R&amp;D &lt;b&gt; &quot;x&quot; don&#39;t don&apos;t it&rsquo;s", "R&D <b> \"x\" don't don't it’s"), ("&ldquo;hi&rdquo; &lsquo;x&rsquo;", "“hi” ‘x’"),
        ("&#8377;5 &#x20B9;5 &#X20b9;5 &euro;5", "₹5 ₹5 ₹5 €5"),
        ("a&nbsp;b&ensp;c\u{A0}\u{3000}d", "a b c d"), ("&amp;lt; &amp;amp;", "&lt; &amp;"), ("AT&T a&b; &unknown; &; &#; &#x; &#xD800; &#99999999;", "AT&T a&b; &unknown; &; &#; &#x; &#xD800; &#99999999;"),
        ("caf&eacute; &Eacute; 20&deg; 5&times;5 &raquo;", "café É 20° 5×5 »"),
        ("It&#146;s &#150; old", "It’s – old"), ("a&#0;b\u{0}c\u{7}", "abc"), ("in&shy;visible zero\u{200B}width\u{FEFF}", "invisible zerowidth"), ("क्\u{200D}ष 👨‍👩‍👧", "क्\u{200D}ष 👨‍👩‍👧"),
        ("  a \n\n\t b\r\n c  ", "a b c"), ("", ""), ("   ", ""), ("<p></p>", ""), ("plain", "plain"),
    ])
    func readLikeAPersonWould(_ html: String, _ text: String) { #expect(Extract.readableText(html: html) == text) }

    /// The same article with another ad, token and script reads the same.
    @Test func hiddenPartsDontCount() {
        func page(_ token: String) -> String {
            "<html><head><meta name='csrf' content='\(token)'><script>var t='\(token)'</script></head><body data-t=\"\(token)\">" +
            "<!-- \(token) --><p id='\(token)'>Price: <b>₹1,234</b></p><noscript>\(token)</noscript></body></html>"
        }
        #expect(Extract.readableText(html: page("abc")) == "Price: ₹1,234")
        #expect(Extract.readableText(html: page("abc")) == Extract.readableText(html: page("x>y")))
    }

    @Test(arguments: 0..<8)
    func surviveAnything(_ seed: Int) {
        var random = Seeded(seed)
        let tags = ["<", ">", "</", "/>", "<!--", "-->", "<script", "<script>", "</script>", "<svg", "<svg>", "</svg>", "<p class=\"", "<a b='", "=\"", "'", "\"", "=", "<head>", "<title>", "&", "&amp;", "&#", "&#x", ";", "&lt;", "a", " "]
        for _ in 0..<300 {
            let html = (0..<random.number(0...30)).map { _ in random.oneIn(4) ? Nasty.text(&random, pieces: 1...2) : random.pick(tags) }.joined()
            let text = Extract.readableText(html: html)
            #expect(text.unicodeScalars.count <= html.unicodeScalars.count)
            #expect(!text.contains("  ") && text == text.trimmingCharacters(in: .whitespaces), "\(html.debugDescription)")
            _ = Extract.number(in: html)
            _ = Extract.parts(of: html)
        }
    }

    /// 2 MB each, including pages built to be slow.
    @Test(arguments: [
        "<tr class=\"x\"><td><a href=\"/p/1\">Item &amp; thing</a></td><td>₹1,234</td><td>some more words here</td></tr>\n", "plain words without any markup at all ", "<", "<a ", "<a b=\"", "<a b='>\"", "<!--",
        "<!-- ", "<svg>", "<svg", "<template>x", "<noscript ", "&", "&amp", "&#", "</", "=\"", "a > b < c ", "\u{301}", "<script>x</script>", "<title>",
    ])
    func stayQuick(_ piece: String) {
        #if DEBUG
        let size = 150_000    // debug builds are some ten times slower
        #else
        let size = 2_000_000
        #endif
        let html = String(repeating: piece, count: size / piece.utf8.count)
        expectQuick { _ = Extract.readableText(html: html) }
        expectQuick { _ = Extract.number(in: html) }
        expectQuick { _ = WatchJudge.change(from: html, to: html + "x") }
    }
}

@Suite struct Patterns {
    @Test func pickTheFirstGroup() {
        #expect(Extract.match(#"load: ([\d.]+)"#, in: "up 3 days, load: 1.25 0.9") == .success("1.25"))
        #expect(Extract.match(#"\d+"#, in: "a 12 b 34") == .success("12"))
        #expect(Extract.match("^b.*$", in: "a\nbcd\ne") == .success("bcd"))
        #expect(Extract.match("(x)|b", in: "abc") == .success("b"))
        #expect(Extract.match("🎂(.)", in: "a🎂👍b") == .success("👍"))
        #expect(Extract.match("z", in: "abc") == .failure(CheckProblem("Nothing matched “z”")))
        #expect(Extract.match("(", in: "abc") == .failure(CheckProblem("“(” isn’t a valid regular expression")))
        #expect(Extract.match("()", in: "abc") == .success(""))
    }

    /// The pattern is the user's own, so nothing stops it from being a bad one.
    @Test func givesUpOnARunawayPattern() {
        let time = ContinuousClock().measure { #expect(Extract.match("(a+)+$", in: String(repeating: "a", count: 60) + "b") == .failure(CheckProblem("“(a+)+$” takes too long to search for"))) }
        #expect(time < .seconds(12 * slowness))
    }
}

@Suite struct FeedReading {
    private func read(_ text: String) -> [FeedItem]? { FeedParser.parse(Data(text.utf8)) }
    private func rss(_ items: String) -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\"?><rss version=\"2.0\"><channel><title>Feed</title><link>https://x.com</link><image><title>Logo</title></image>\(items)</channel></rss>" }

    @Test func rssAndAtom() {
        #expect(read(rss("<item><title>A &amp; B</title><link>https://x.com/a</link><guid isPermaLink=\"false\">1</guid></item><item><title><![CDATA[<b>C</b> & D]]></title><link> https://x.com/c </link></item>")) ==
            [FeedItem(id: "1", title: "A & B", link: "https://x.com/a"), FeedItem(id: "https://x.com/c", title: "C & D", link: "https://x.com/c")])
        #expect(read("<feed xmlns=\"http://www.w3.org/2005/Atom\"><id>feed</id><title>Feed</title><entry><id>1</id>" +
            "<title type=\"html\">A &lt;i&gt;b&lt;/i&gt;</title><link rel=\"self\" href=\"s\"/><link rel=\"alternate\" href=\"https://x.com/a\"/><link rel=\"enclosure\" href=\"e\"/></entry></feed>") ==
            [FeedItem(id: "1", title: "A b", link: "https://x.com/a")])
        #expect(read("<rdf:RDF xmlns:rdf=\"r\"><channel><title>x</title></channel><item rdf:about=\"1\"><title>A</title><link>l</link></item></rdf:RDF>") == [FeedItem(id: "l", title: "A", link: nil)])
        #expect(read(rss("")) == [])
        #expect(read(rss("<item><description>x</description></item><item><guid>1</guid></item><item><title>T</title></item>")) == [FeedItem(id: "1", title: "Untitled", link: nil), FeedItem(id: "T", title: "T", link: nil)])
    }

    /// An entry can carry details of its own that are named like the entry's: where it was copied from, a picture, a podcast's title.
    @Test func onlyTheEntryItselfCounts() {
        #expect(read("<feed><entry><source><id>src</id><title>Source</title><link href=\"s\"/></source><id>1</id><title>A</title>" +
            "<link rel=\"replies\" href=\"r\"/><link href=\"https://x.com/a\"/><link rel=\"alternate\" href=\"b\"/></entry></feed>") == [FeedItem(id: "1", title: "A", link: "https://x.com/a")])
        #expect(read("<feed><entry><id>1</id><title>A</title><source><id>src</id><title>Source</title></source></entry></feed>") == [FeedItem(id: "1", title: "A", link: nil)])
        #expect(read(rss("<item><itunes:title>no</itunes:title><media:group><title>no</title></media:group><title>A</title><guid>1</guid></item>")) == [FeedItem(id: "1", title: "A", link: nil)])
        #expect(read("<feed><entry><id>1</id><title type=\"xhtml\"><div>Some <b>bold</b> title</div></title></entry></feed>") == [FeedItem(id: "1", title: "Some bold title", link: nil)])
    }

    @Test func brokenFeeds() {
        let two = [FeedItem(id: "1", title: "Tom & Jerry", link: "https://x.com/?a=1&b=2"), FeedItem(id: "2", title: "B", link: nil)]
        let items = "<item><title>Tom & Jerry</title><link>https://x.com/?a=1&b=2</link><guid>1</guid></item><item><title>B</title><guid>2</guid></item>"
        #expect(read(rss(items)) == two)
        // Repairing it must not make the same entry look like another one.
        #expect(read(rss(items.replacingOccurrences(of: "&", with: "&amp;"))) == two)
        #expect(read(rss(items.replacingOccurrences(of: "https://x.com/?a=1&b=2", with: "<![CDATA[https://x.com/?a=1&b=2]]>"))) == two)
        #expect(read(rss("<item><title>A&nbsp;B &mdash; C</title><guid>1</guid></item>")) == [FeedItem(id: "1", title: "A B — C", link: nil)])
        #expect(read("\n\n  " + rss("<item><title>A</title><guid>1</guid></item>")) == [FeedItem(id: "1", title: "A", link: nil)])
        // A cut-off first look would make the missing entries seem new on the next one.
        #expect(read("<rss><channel><item><title>A</title><guid>1</guid></item><item><title>B</ti") == nil)
        #expect(read("<rss><channel><item><title>A</title>") == nil)
        let latin = Data("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><rss><channel><item><title>Caf".utf8) + Data([0xE9]) + Data(" & bar</title><guid>1</guid></item></channel></rss>".utf8)
        #expect(FeedParser.parse(latin) == [FeedItem(id: "1", title: "Café & bar", link: nil)])
    }

    @Test(arguments: ["", " ", "hello", "<html><head><title>x</title></head><body>&nbsp;</body></html>", "<svg/>", "{\"a\":1}", "<rss", "&&&"])
    func whatIsNoFeed(_ text: String) { #expect(read(text) == nil) }

    @Test func survivesAnything() {
        var random = Seeded(7)
        let tags = ["<rss>", "<feed>", "<item>", "</item>", "<entry>", "</entry>", "<title>", "</title>", "<guid>", "</guid>", "<link>", "</link>", "<link href=\"x\"/>", "<![CDATA[", "]]>",
                    "<!DOCTYPE x [<!ENTITY a \"b\">]>", "&a;", "&", "<?xml version=\"1.0\"?>"]
        for _ in 0..<800 {
            let text = (0..<random.number(0...25)).map { _ in random.oneIn(4) ? random.pick(Nasty.bits) : random.pick(tags) }.joined()
            for item in read(text) ?? [] { #expect(!item.id.isEmpty && !item.title.isEmpty) }
        }
    }

    /// The "billion laughs" file, a few lines that would grow to gigabytes.
    @Test func doesNotExplode() {
        let bombs = (1...9).map { "<!ENTITY l\($0) \"\(String(repeating: "&l\($0 - 1);", count: 10))\">" }.joined()
        expectQuick { _ = read("<?xml version=\"1.0\"?><!DOCTYPE rss [<!ENTITY l0 \"lol\">\(bombs)]><rss><channel><item><title>&l9;</title><guid>1</guid></item></channel></rss>") }
    }
}
