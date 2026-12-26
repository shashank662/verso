import Foundation

/// Pulls a value out of a response.
public enum Extract {
    /// Finds the first number in a piece of text: "₹1,23,456.50" → 123456.5.
    public static func number(in text: String) -> Double? {
        // The first digit says where the number is. Searching for that alone keeps megabytes without any number quick.
        guard let digit = text.utf8.firstIndex(where: { (48...57).contains($0) }),
              let match = text[digit...].prefixMatch(of: /(?:[0-9]{1,3}(?:,[0-9]{2,3})+(?![0-9])|[0-9]+)(?:\.[0-9]+)?(?:[eE][+\-]?[0-9]+)?/.matchingSemantics(.unicodeScalar)) else { return nil }
        var number = match.output.replacing(",", with: "")
        var before = text[..<digit].suffix(8)
        // "$.50" is half a dollar, but "Rs.500" and "wait...5" are whole numbers.
        if before.last == ".", !(before.dropLast().last.map { $0.isLetter || $0.isNumber || $0 == "." } ?? false) {
            number = "0." + number
            before.removeLast()
        }
        // "-₹500" is five hundred down. The dash in "covid-19" and in "Gold - 75,000" only joins or separates.
        if before.contains(/(?:^|[^\p{L}\p{N}])[-−](?:(?:\p{Sc}|Rs\.?)\s?)?$/) { number = "-" + number }
        return Double(number).flatMap { $0.isFinite ? $0 : nil }
    }

    // MARK: JSON

    /// One value inside a JSON document, with the path that leads to it.
    public struct Leaf: Hashable, Sendable, Identifiable {
        public var path: String
        public var value: String
        public var id: String { path }
    }

    enum PathPart: Equatable { case key(String), index(Int) }

    /// Accepts `data.items[0].price`, `$.data.items[-1]`, `a["odd.key"]` and a final `.length`.
    static func parts(of path: String) -> [PathPart]? {
        var parts: [PathPart] = []
        // Read by scalars, not characters: a key can start with an accent that would melt into the quote before it.
        var rest = Substring(path.trimmingCharacters(in: .whitespaces)).unicodeScalars
        // "$" stands for the whole document, unless it starts a name such as "$id".
        if rest.first == "$", [nil, ".", "["].contains(rest.dropFirst().first) { rest.removeFirst() }
        while let c = rest.first {
            if c == "." { rest.removeFirst(); if rest.isEmpty { return nil }; continue }
            if c == "[" {
                rest = rest.dropFirst().drop { $0 == " " }
                if let quote = rest.first, quote == "\"" || quote == "'" {
                    rest.removeFirst()
                    guard let key = quotedKey(&rest, until: quote) else { return nil }
                    parts.append(.key(key))
                } else {
                    let digits = rest.prefix { $0 != "]" && $0 != " " }
                    guard let n = Int(String(digits)) else { return nil }
                    parts.append(.index(n))
                    rest = rest[digits.endIndex...]
                }
                rest = rest.drop { $0 == " " }
                guard rest.first == "]" else { return nil }
                rest.removeFirst()
                continue
            }
            let end = rest.firstIndex { $0 == "." || $0 == "[" } ?? rest.endIndex
            parts.append(.key(String(rest[..<end])))
            rest = rest[end...]
        }
        return parts
    }

    /// Reads up to the closing quote and past it. A backslash makes a quote, or another backslash, part of the key.
    private static func quotedKey(_ rest: inout Scalars, until quote: Unicode.Scalar) -> String? {
        var key = String.UnicodeScalarView()
        while let c = rest.popFirst() {
            if c == quote { return String(key) }
            if c == "\\", let next = rest.first, next == "\"" || next == "'" || next == "\\" { key.append(next); rest.removeFirst() } else { key.append(c) }
        }
        return nil
    }

    public static func value(at path: String, in data: Data) -> Result<String, CheckProblem> {
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) } catch {
            return .failure(CheckProblem("The response isn’t JSON"))
        }
        guard let parts = parts(of: path) else { return .failure(CheckProblem("“\(path)” isn’t a valid path")) }
        var node = root
        for (i, part) in parts.enumerated() {
            switch part {
            case .key(let key):
                if let object = node as? [String: Any], let next = object[key] { node = next; continue }
                if let list = node as? [Any], key == "length", i == parts.count - 1 { return .success(String(list.count)) }
            case .index(let n):
                if let list = node as? [Any] {
                    let index = n < 0 ? list.count + n : n
                    if list.indices.contains(index) { node = list[index]; continue }
                }
            }
            return .failure(CheckProblem("“\(path)” is not in the response"))
        }
        return .success(text(of: node))
    }

    private static func text(of node: Any) -> String {
        switch node {
        case let string as String: return string
        case is NSNull: return "null"
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        // Put together here because the system's writer turns 1.1 into 1.1000000000000001.
        case let object as [String: Any]: return "{" + object.sorted { $0.key < $1.key }.map { quoted($0.key) + ":" + json($0.value) }.joined(separator: ",") + "}"
        case let list as [Any]: return "[" + list.map(json).joined(separator: ",") + "]"
        default: return ""
        }
    }

    private static func json(_ node: Any) -> String { (node as? String).map(quoted) ?? text(of: node) }

    private static func quoted(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// Every simple value in a document, so the right one can be picked from a list instead of typing its path.
    public static func leaves(in data: Data, limit: Int = 400) -> [Leaf] {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return [] }
        var result: [Leaf] = []
        func walk(_ node: Any, _ path: String) {
            guard result.count < limit else { return }
            if let object = node as? NSDictionary {
                // Don't bridge and sort every key of a huge response just to offer the first few choices.
                let keys = object.keyEnumerator()
                while result.count < limit, let key = keys.nextObject() as? String, let value = object[key] {
                    if key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_\-]*/) != nil { walk(value, path.isEmpty ? key : path + "." + key); continue }
                    let escaped = key.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
                    walk(value, path + "[\"" + escaped + "\"]")
                }
            } else if let list = node as? [Any] {
                if !path.isEmpty { result.append(Leaf(path: path + ".length", value: String(list.count))) }
                for (i, item) in list.enumerated().prefix(20) {
                    guard result.count < limit else { break }
                    walk(item, "\(path)[\(i)]")
                }
            } else {
                result.append(Leaf(path: path, value: WatchJudge.clip(text(of: node), to: 120)))
            }
        }
        walk(root, "")
        return result.sorted { $0.path < $1.path }
    }

    // MARK: Web pages

    private typealias Scalars = Substring.UnicodeScalarView

    /// The words a person would read on the page. Markup, scripts and hidden tokens change on every load, so they are dropped.
    public static func readableText(html: String, separateTags: Bool = true) -> String {
        var out = String.UnicodeScalarView()
        var rest = Substring(html).unicodeScalars
        var lastWasSpace = true
        // Tags already known to be closed nowhere, so a page full of them is not searched to its end each time.
        var neverClosed: Set<String> = []
        func emit(_ scalar: Unicode.Scalar) {
            if scalar.properties.isWhitespace {
                if !lastWasSpace { out.append(" "); lastWasSpace = true }
            } else if !isInvisible(scalar) { out.append(scalar); lastWasSpace = false }
        }
        while let c = rest.first {
            if c == "<", let next = rest.dropFirst().first, isLetter(next) || next == "/" || next == "!" || next == "?" {
                // "<" only starts a tag when one of these follows. "a < b" is text.
                if hasPrefix(rest, "<!--") {
                    rest = end(of: "-->", in: rest).map { rest[$0...] } ?? rest[rest.endIndex...]
                } else {
                    skipTag(&rest, &neverClosed)
                    if separateTags { emit(" ") }
                }
            } else if c == "&", let (decoded, end) = entity(at: rest) {
                decoded.unicodeScalars.forEach(emit)
                rest = rest[end...]
            } else {
                emit(c)
                rest.removeFirst()
            }
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }

    /// Moves past the tag at the start, and past everything inside it when that is not for reading.
    private static func skipTag(_ rest: inout Scalars, _ neverClosed: inout Set<String>) {
        let hidden = ["script", "style", "noscript", "template", "svg"].first { opens($0, rest) }
        let tag = rest[..<endOfTag(rest)]
        rest = rest[tag.endIndex...]
        guard let hidden, !neverClosed.contains(hidden), !(hidden == "svg" && tag.dropLast().last == "/") else { return }
        if let close = end(of: "</" + hidden, in: rest) {
            rest = rest[close...]
            rest = rest[endOfTag(rest)...]
        } else if hidden == "script" || hidden == "style" {
            // A browser treats the rest of the page as part of these too.
            rest = rest[rest.endIndex...]
        } else {
            neverClosed.insert(hidden)
        }
    }

    /// Just past the ">" that ends the tag at the start. One inside a quoted attribute is not the end: <a title="a > b">.
    private static func endOfTag(_ text: Scalars) -> String.Index {
        var quote: Unicode.Scalar?, afterEquals = false, fallback: String.Index?
        for i in text.indices {
            let c = text[i]
            if c == ">" {
                if quote == nil { return text.index(after: i) }
                fallback = fallback ?? text.index(after: i)
            } else if let open = quote {
                if c == open { quote = nil }
            } else if afterEquals, c == "\"" || c == "'" {
                quote = c
            }
            if c != " ", c != "\n", c != "\t", c != "\r" { afterEquals = c == "=" && quote == nil }
        }
        // The quote was never closed, so it can't have meant anything.
        return fallback ?? text.endIndex
    }

    private static func isLetter(_ c: Unicode.Scalar) -> Bool { ("a"..."z").contains(c) || ("A"..."Z").contains(c) }
    private static func lower(_ c: Unicode.Scalar) -> UInt32 { ("A"..."Z").contains(c) ? c.value + 32 : c.value }

    /// Control characters, and those that only say where a word may be split.
    private static func isInvisible(_ c: Unicode.Scalar) -> Bool {
        c.value < 32 || (0x7F...0x9F).contains(c.value) || c == "\u{AD}" || c == "\u{200B}" || c == "\u{2060}" || c == "\u{FEFF}"
    }

    /// Ignores case. `prefix` has to be lower case.
    private static func hasPrefix(_ text: Scalars, _ prefix: String) -> Bool {
        var i = text.startIndex
        for p in prefix.unicodeScalars {
            guard i < text.endIndex, lower(text[i]) == p.value else { return false }
            i = text.index(after: i)
        }
        return true
    }

    private static func opens(_ tag: String, _ text: Scalars) -> Bool {
        guard hasPrefix(text, "<" + tag) else { return false }
        // "<style" must not match "<styled-box>".
        return text.dropFirst(tag.count + 1).first.map { !isLetter($0) && $0 != "-" } ?? true
    }

    /// The index just past `needle`, ignoring case.
    private static func end(of needle: String, in text: Scalars) -> String.Index? {
        guard let first = needle.unicodeScalars.first?.value else { return nil }
        for i in text.indices where text[i].value == first && hasPrefix(text[i...], needle) {
            return text.index(i, offsetBy: needle.unicodeScalars.count)
        }
        return nil
    }

    /// Decodes "&amp;" and the like at the start of `text`. nil when it is just an ampersand.
    private static func entity(at text: Scalars) -> (String, String.Index)? {
        let window = text.dropFirst().prefix(12)
        guard let semicolon = window.firstIndex(of: ";") else { return nil }
        let name = String(window[..<semicolon])
        guard let decoded = entities[name] ?? character(numbered: name) else { return nil }
        return (decoded, text.index(after: semicolon))
    }

    private static func character(numbered name: String) -> String? {
        guard name.first == "#" else { return nil }
        let digits = name.dropFirst()
        guard let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits) else { return nil }
        return windows1252[code] ?? Unicode.Scalar(code).map(String.init)
    }

    /// Old pages number these the way Windows did.
    private static let windows1252: [UInt32: String] = [128: "€", 133: "…", 145: "‘", 146: "’", 147: "“", 148: "”", 149: "•", 150: "–", 151: "—", 153: "™"]

    private static let entities: [String: String] = {
        let names = """
            amp & lt < gt > quot " apos ' lsquo ‘ rsquo ’ sbquo ‚ ldquo “ rdquo ” bdquo „ laquo « raquo » lsaquo ‹ rsaquo › ndash – mdash — hellip …
            middot · bull • times × divide ÷ minus − plusmn ± deg ° micro µ copy © reg ® trade ™ sect § para ¶ euro € pound £ yen ¥ cent ¢
            larr ← rarr → uarr ↑ darr ↓ harr ↔ frac12 ½ frac14 ¼ frac34 ¾ sup2 ² sup3 ³ le ≤ ge ≥ ne ≠ asymp ≈ infin ∞ iexcl ¡ iquest ¿ check ✓ hearts ♥
            agrave à aacute á acirc â atilde ã auml ä aring å aelig æ ccedil ç egrave è eacute é ecirc ê euml ë igrave ì iacute í icirc î iuml ï
            ntilde ñ ograve ò oacute ó ocirc ô otilde õ ouml ö oslash ø ugrave ù uacute ú ucirc û uuml ü yacute ý yuml ÿ szlig ß
            Agrave À Aacute Á Acirc Â Atilde Ã Auml Ä Aring Å AElig Æ Ccedil Ç Egrave È Eacute É Ecirc Ê Euml Ë Ntilde Ñ Oacute Ó Ouml Ö Oslash Ø Uacute Ú Uuml Ü
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        var table = ["nbsp": " ", "ensp": " ", "emsp": " ", "thinsp": " ", "shy": "", "zwnj": "\u{200C}", "zwj": "\u{200D}", "lrm": "", "rlm": ""]
        for i in stride(from: 0, to: names.count - 1, by: 2) { table[names[i]] = names[i + 1] }
        return table
    }()

    // MARK: Text

    /// How long a pattern may search. Some, such as (a+)+$, would otherwise keep going for years.
    private static let patience = Duration.seconds(2)

    /// The first capture group, or the whole match when there is none.
    public static func match(_ pattern: String, in text: String) -> Result<String, CheckProblem> {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return .failure(CheckProblem("“\(pattern)” isn’t a valid regular expression"))
        }
        var found: NSTextCheckingResult?, tookTooLong = false
        let start = ContinuousClock.now
        regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            found = match
            tookTooLong = match == nil && ContinuousClock.now - start > patience
            if match != nil || tookTooLong { stop.pointee = true }
        }
        if tookTooLong { return .failure(CheckProblem("“\(pattern)” takes too long to search for")) }
        guard let found else { return .failure(CheckProblem("Nothing matched “\(pattern)”")) }
        let group = found.numberOfRanges > 1 && found.range(at: 1).location != NSNotFound ? 1 : 0
        return .success(Range(found.range(at: group), in: text).map { String(text[$0]) } ?? "")
    }
}

public struct CheckProblem: Error, Hashable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// Reads RSS and Atom.
public final class FeedParser: NSObject, XMLParserDelegate {
    private var items: [FeedItem] = []
    private var isFeed = false
    /// How deep inside an entry we are: 0 outside, 1 directly in it. Deeper down, an entry may name the feed it was copied
    /// from, with a title and an id of its own.
    private var depth = 0
    private var id = "", title = "", link = "", text = ""
    private var hasPageLink = false
    private var published: Date?, updated: Date?
    private lazy var rssDate: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return format
    }()

    /// Entries in the order the feed lists them, or nil when the data is not a feed.
    public static func parse(_ data: Data) -> [FeedItem]? {
        // A blank line at the top is a common mistake, and strictly not allowed.
        let data = Data(data.drop { [0x20, 0x09, 0x0A, 0x0D].contains($0) })
        if let items = read(data) { return items }
        // Repair bare ampersands and HTML entities, but never learn a partial list as the first look.
        guard data.contains(0x26) else { return nil }
        return read(escapingAmpersands(data))
    }

    /// Escapes every "&" that doesn't start something XML knows. Works on bytes, so the encoding of the feed doesn't matter.
    private static func escapingAmpersands(_ data: Data) -> Data {
        let known = ["amp;", "lt;", "gt;", "quot;", "apos;", "#"].map { Data($0.utf8) }
        var result = Data(capacity: data.count + 1024)
        for i in data.indices {
            result.append(data[i])
            if data[i] == 0x26, !known.contains(where: { data[(i + 1)...].starts(with: $0) }) { result.append(contentsOf: "amp;".utf8) }
        }
        return result
    }

    private static func read(_ data: Data) -> [FeedItem]? {
        let delegate = FeedParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), parser.parserError == nil, delegate.isFeed, delegate.depth == 0 else { return nil }
        return delegate.items
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if depth > 0 {
            depth += 1
            if depth == 2 { text = "" }
            // Atom keeps the address in an attribute and may list several. The page itself is "alternate", which is also what no "rel" means.
            if depth == 2, name == "link", let href = attributes["href"] {
                let isPage = attributes["rel"] == nil || attributes["rel"] == "alternate"
                if link.isEmpty || (isPage && !hasPageLink) { link = href }
                hasPageLink = hasPageLink || isPage
            }
        } else if name == "item" || name == "entry" {
            (published, updated) = (nil, nil)
            (depth, id, title, link, hasPageLink) = (1, "", "", "", false)
        } else if name == "rss" || name == "feed" || name == "rdf:RDF" {
            isFeed = true
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    public func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard depth > 0 else { return }
        depth -= 1
        if depth == 1 {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Some feeds escape twice. An address or id has to come out the same either way.
            let address = value.replacing("&amp;", with: "&")
            switch name {
            case "title" where title.isEmpty: title = Extract.readableText(html: value)
            case "guid" where id.isEmpty, "id" where id.isEmpty: id = address
            case "link" where link.isEmpty: link = address
            case "pubDate" where value.utf8.count <= 64: published = rssDate.date(from: value)
            case "published", "dc:date": published = Forge.date(value)
            case "updated": updated = Forge.date(value)
            default: break
            }
        } else if depth == 0, let key = [id, link, title].first(where: { !$0.isEmpty }) {
            var item = FeedItem(id: key, title: title.isEmpty ? "Untitled" : title, link: Fetcher.webLink(link)?.absoluteString)
            item.date = published ?? updated
            items.append(item)
        }
    }
}
