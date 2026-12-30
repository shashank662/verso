import Foundation
import Synchronization

private protocol Titled { var title: String { get set } }

/// Turns "call mom tomorrow at 6 #family" into a title, a date and a label.
///
/// Deterministic and offline. The interface always shows what was understood before saving, so a wrong guess is visible.
/// When in doubt the words are left alone: a missing date is quickly added, but a title with a hole in it has to be typed again.
public struct QuickParse {
    public struct Parsed: Hashable, Sendable, Titled {
        public var title: String
        public var due: Due?
        public var repeats = Repeat.never
        public var labels: [String] = []
        public var kind = IssueKind.task
        public var priority = Priority.medium
        /// Who is on it. Empty when nobody was named.
        public var person = ""
    }

    let now: Date
    private let systemCalendar: Calendar
    var calendar: Calendar { systemCalendar.gregorian }
    private let locale: Locale
    /// Everybody known so far, so that "@anna" becomes Anna Berg. nil while tasks have no person, and then an "@" is only an "@".
    public let people: [String]?

    public init(now: Date = .now, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent, people: [String]? = nil) {
        self.now = now
        systemCalendar = calendar
        self.locale = locale
        self.people = people
    }

    // MARK: Entry points

    private static let pasteMark = "\u{5}", codeMark = "\u{F8F6}"

    /// A paste can be a whole log. Look for instructions only on its first line and near the end.
    /// Stand in for the rest with a word so labels beside it still know which end they're at.
    private func readingEnds<T: Titled>(of text: String, _ read: (String) -> T) -> T {
        let head = 312, tail = 200
        guard text.utf8.count > head + tail,
              let limit = text.index(text.startIndex, offsetBy: head + tail, limitedBy: text.endIndex),
              limit < text.endIndex else { return read(text) }
        let first = text.prefix(head)
        // A label or a name cut in two mustn't be read as a shorter one.
        let boundary = first.firstIndex(where: \.isNewline) ?? first.lastIndex(where: \.isWhitespace)
        let start = boundary.map { text.index(after: $0) } ?? text.startIndex
        let end = text.suffix(tail).firstIndex(where: \.isWhitespace) ?? text.endIndex
        let left = text[..<start], right = text[end...]
        var word = Self.pasteMark + "x" + Self.pasteMark
        while left.contains(word) || right.contains(word) { word += Self.pasteMark }
        var parsed = read(String(left) + word + right)
        guard let gap = parsed.title.range(of: word) else { parsed = read(""); parsed.title = text; return parsed }
        parsed.title.replaceSubrange(gap, with: text[start..<end])
        return parsed
    }

    /// Only labels are looked for in an idea. The rest stays as typed, indents and empty lines included.
    public func idea(_ text: String) -> Parsed {
        // "#include" in a piece of code is no label. A letter stands in for the code, however long the text is.
        let code = NoteText.code(in: text), stand = Self.codeMark + "字" + Self.codeMark
        guard !code.isEmpty, !text.contains(Self.codeMark) else { return readingEnds(of: text, readIdea) }
        var short = "", place = text.startIndex
        for range in code { short += text[place..<range.lowerBound] + stand; place = range.upperBound }
        var parsed = readingEnds(of: short + text[place...], readIdea)
        var title = "", rest = parsed.title[...]
        for range in code {
            // Never without the code.
            guard let gap = rest.range(of: stand) else { return Parsed(title: text) }
            title += rest[..<gap.lowerBound] + text[range]
            rest = rest[gap.upperBound...]
        }
        parsed.title = title + rest
        return parsed
    }

    private func readIdea(_ text: String) -> Parsed {
        var words = text.filter { !Self.isMark($0) }
        let labels = takeLabels(from: &words)
        putBack(labels.map(Taken.label), in: &words)
        return Parsed(title: tidy(words, or: text), labels: Store.cleanLabels(labels))
    }

    public func reminder(_ text: String) -> Parsed { readingEnds(of: text, readReminder) }

    private func readReminder(_ text: String) -> Parsed {
        var words = Self.singleSpaced(text.filter { !Self.isMark($0) })
        let labels = takeLabels(from: &words)
        let wasAsked = cut(#"^[\s\#(Self.marks)]*(?:please\s)?(?:remind\sme|reminder|remember)\b[:,]?"#, from: &words) { _ in true } != nil
        let (due, repeats) = schedule(in: &words)
        // "remind me tomorrow to call", or just "tomorrow to call". Otherwise a leading "that" or "about" belongs to the title.
        cut(wasAsked ? #"^[\s\#(Self.marks)]*(?:to|that|about|of|for)(?=\s|$)"# : #"^[\s\x02]*\x03[\s\#(Self.marks)]*to(?=\s|$)"#, from: &words) { _ in true }
        putBack(labels.map(Taken.label), in: &words)
        return Parsed(title: tidy(words, or: text), due: due, repeats: repeats, labels: Store.cleanLabels(labels))
    }

    public func issue(_ text: String) -> Parsed { readingEnds(of: text, readIssue) }

    private func readIssue(_ text: String) -> Parsed {
        var words = Self.singleSpaced(text.filter { !Self.isMark($0) })
        let labels = takeLabels(from: &words)
        var result = Parsed(title: "", labels: Store.cleanLabels(labels)), taken = labels.map(Taken.label)
        result.person = takePerson(from: &words, &taken)
        if let kind = cut(#"^[\s\#(Self.marks)]*(bug|story|task)\s?:"#, from: &words, { IssueKind(rawValue: $0[1] ?? "") }) { result.kind = kind }
        if let priority = cut(Self.from + "(!(?:urgent|high|medium|med|low)|!{2,3})" + Self.to, from: &words, { Self.priority($0[1]) }) { result.priority = priority }
        result.due = schedule(in: &words, task: true).0
        putBack(taken, in: &words)
        result.title = tidy(words, or: text)
        return result
    }

    private static func priority(_ word: String?) -> Priority {
        switch word { case "!urgent", "!!!": .urgent; case "!high", "!!": .high; case "!low": .low; default: .medium }
    }

    // MARK: Taking words out

    /// Stand-ins for what was taken out of the text: a word, a label (or a person), a date. Control characters, because nobody types
    /// them and they never melt into the letter next to them.
    private static let gone: Character = "\u{1}", label: Character = "\u{2}", when: Character = "\u{3}"
    private static let repeating: Character = "\u{4}", impossible: Character = "\u{6}"
    private static let marks = #"\x01\x02\x03"#
    private static func isMark(_ c: Character) -> Bool { c == gone || c == label || c == when || c == repeating || c == impossible }

    /// What a label's mark stands for, in the order they are in.
    private enum Taken {
        case label(String), person(String)
        /// Somebody besides the one who is on it. Goes back as it was typed.
        case other(String)
    }

    /// Cuts out the first match that `read` can make sense of. One it can't, such as 31/2, stays in the text untouched.
    @discardableResult
    private func cut<T>(_ pattern: String, from text: inout String, last reach: Int? = nil, leaving mark: Character = QuickParse.gone, _ read: ([String?]) -> T?) -> T? {
        guard let (range, value) = look(for: pattern, in: text, last: reach, read) else { return nil }
        remove(range, from: &text, leaving: mark)
        return value
    }

    private func remove(_ range: Range<String.Index>, from text: inout String, leaving mark: Character) {
        // A label in between is still needed.
        text.replaceSubrange(range, with: String(mark) + text[range].filter { $0 == Self.label })
    }

    /// `read` gets the whole match and then its groups, in lower case. nil groups are ones that did not take part.
    /// `reach` limits the search to that many characters at the end.
    private func look<T>(for pattern: String, in text: String, last reach: Int? = nil, _ read: ([String?]) -> T?) -> (Range<String.Index>, T)? {
        let start = reach.flatMap { text.index(text.endIndex, offsetBy: -$0, limitedBy: text.startIndex) } ?? text.startIndex
        // What comes before the part being searched still decides whether a word starts there.
        for match in Self.regex(pattern)?.matches(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds], range: NSRange(start..., in: text)) ?? [] {
            let groups = self.groups(of: match, in: text)
            if let range = Range(match.range, in: text), let value = read(groups) { return (range, value) }
        }
        return nil
    }

    private func groups(of match: NSTextCheckingResult, in text: String) -> [String?] {
        (0..<match.numberOfRanges).map { i in Range(match.range(at: i), in: text).map { text[$0].lowercased() } }
    }

    /// Keep each phrase together while looking for a deadline elsewhere. One pass matters
    /// when a long paste contains the same words many times.
    private func hide(_ ranges: [Range<String.Index>], in text: inout String, as mark: Character) -> [String] {
        guard !ranges.isEmpty else { return [] }
        var phrases = [String](), masked = "", copied = text.startIndex
        for range in ranges where range.lowerBound >= copied {
            phrases.append(String(text[range]))
            masked += text[copied..<range.lowerBound]
            masked.append(mark)
            copied = range.upperBound
        }
        text = masked + text[copied...]
        return phrases
    }

    private func restore(_ phrases: [String], for mark: Character, in text: inout String) {
        guard !phrases.isEmpty else { return }
        var rest = phrases.makeIterator(), result = ""
        for c in text {
            if c == mark, let phrase = rest.next() { result += phrase }
            else { result.append(c) }
        }
        text = result
    }

    /// The patterns never contain anything that was typed, so there is a fixed number of them.
    private static let compiled = Mutex<[String: NSRegularExpression]>([:])
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        compiled.withLock { known in
            if let regex = known[pattern] { return regex }
            let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            // A mistake in a pattern would otherwise only show as a date that is never found.
            assert(regex != nil, "Not a valid pattern: \(pattern)")
            known[pattern] = regex
            return regex
        }
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        regex(pattern)?.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template) ?? text
    }

    // MARK: Labels

    /// Takes "#work" out of the text and leaves a mark, so "#friday" is never read as a date. `putBack` decides what becomes of it.
    private func takeLabels(from text: inout String) -> [String] {
        var labels: [String] = [], rest = "", copied = text.startIndex
        for match in text.matches(of: /(^|\s)#(\p{L}[\p{L}\p{N}_\-]*)/) {
            let name = String(match.output.2)
            if Self.isColour(name) { continue }
            labels.append(name)
            rest += text[copied..<match.range.lowerBound] + match.output.1 + String(Self.label)
            copied = match.range.upperBound
        }
        if !labels.isEmpty { text = rest + text[copied...] }
        return labels
    }

    /// Once dates and priorities are gone, a label at either end goes too. One with words on both sides leaves its own word behind:
    /// "try #swift here" → "try swift here".
    private func putBack(_ taken: [Taken], in text: inout String) {
        guard !taken.isEmpty else { return }
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        let first = text.firstIndex(where: isWord) ?? text.endIndex, last = text.lastIndex(where: isWord) ?? text.startIndex
        var left = taken.makeIterator(), result = ""
        for i in text.indices {
            guard text[i] == Self.label, let next = left.next() else { result.append(text[i]); continue }
            let after = text[text.index(after: i)...]
            // "#mom's" and "#node.js" are the start of a longer word.
            let stays = (first < i && i < last) || after.prefix { !$0.isWhitespace && !Self.isMark($0) && $0 != "," && $0 != ";" }.contains(where: isWord)
            func hangs(_ pattern: String, _ text: String) -> Bool { look(for: pattern, in: text) { _ in true } != nil }
            switch next {
            case .label(let name): result += stays ? name : String(Self.gone)
            case .person(let name): result += stays || hangs(Self.hangsBefore, String(text[..<i].suffix(40))) || hangs(Self.hangsAfter, String(after.prefix(40))) ? name : String(Self.gone)
            case .other(let typed): result += typed
            }
        }
        text = result
    }

    /// "#ff8800" and "#fff" are colours, not labels. "#e2e" and "#b2b" are words.
    private static func isColour(_ word: String) -> Bool {
        guard [3, 6, 8].contains(word.count), word.allSatisfy(\.isHexDigit) else { return false }
        if word.count == 3, word.dropFirst().first == "2" { return false }
        return word.contains(where: \.isNumber) || Set(word.lowercased()).count == 1
    }

    // MARK: Who is on it

    /// Takes "@anna" and @"Anna Berg" out of the text and leaves the same marks as labels do, so dates are found around them in the
    /// same way. Returns who it is.
    ///
    /// The first one counts, but somebody known counts more than a word that only looks like a name: "Remove @MainActor @anna".
    private func takePerson(from text: inout String, _ taken: inout [Taken]) -> String {
        guard let people, text.contains("@") else { return "" }
        var found: [(range: Range<String.Index>, word: String, known: String?)] = []
        // Nobody names twenty people in one task, and a long paste should not be looked through for all of them.
        for match in Self.regex(Self.mention)?.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(20) ?? [] {
            guard var range = Range(match.range, in: text), range.lowerBound >= found.last?.range.upperBound ?? text.startIndex else { continue }
            let quoted = Range(match.range(at: 1), in: text)
            guard var word = (quoted ?? Range(match.range(at: 2), in: text)).map({ String(text[$0]) }), word.contains(where: \.isLetter), word.count <= People.longest else { continue }
            // The whole name of somebody known needs no quotes.
            if quoted == nil, let end = endOfName(startingWith: range, in: text, of: people) { range = range.lowerBound..<end; word = String(text[range].dropFirst()) }
            let known = People.meant(by: word, among: people)
            // "@noon" is a time, unless somebody is called that.
            if known == nil, quoted == nil, Self.timesAndPlaces.contains(word.lowercased()) { continue }
            // "- @anna: fix it", from a list. At the very beginning, the colon would go by itself.
            if text[range.upperBound...].first == ":", !text[..<range.lowerBound].contains(where: { $0.isLetter || $0.isNumber }) { range = range.lowerBound..<text.index(after: range.upperBound) }
            found.append((range, People.clean(word), known))
        }
        guard !found.isEmpty else { return "" }
        let chosen = found.firstIndex { $0.known != nil } ?? 0
        for (i, one) in found.enumerated() {
            taken.insert(i == chosen ? .person(one.word) : .other(String(text[one.range])), at: text[..<one.range.lowerBound].count { $0 == Self.label } + i)
        }
        for one in found.reversed() { text.replaceSubrange(one.range, with: String(Self.label)) }
        return found[chosen].known ?? found[chosen].word
    }

    /// Where the name ends that begins with this one word: "@anna berg", when there is an Anna Berg.
    private func endOfName(startingWith word: Range<String.Index>, in text: String, of people: [String]) -> String.Index? {
        people.compactMap { text.range(of: $0, options: [.anchored, .caseInsensitive, .diacriticInsensitive], range: text.index(after: word.lowerBound)..<text.endIndex)?.upperBound }
            .filter { end in end > word.upperBound && look(for: "^" + Self.nameEnd, in: String(text[end...].prefix(20))) { _ in true } != nil }.max()
    }

    /// Never inside a word, an address or a path: "a@b.com", "@5pm" and "@types/node" are nobody. Groups: with quotes, without.
    private static let mention = from + #"@(?:["“”„]([^"“”„\n\x05\#(marks)]+)["“”]|(\p{L}[\p{L}\p{M}\p{N}_]*(?:(?:-|['’](?!s\b))\p{L}[\p{L}\p{M}\p{N}_]*)*))"# + nameEnd
    private static let nameEnd = #"(?:(?=['’]s\b)|\#(to))"#
    /// An "@" is also short for "at".
    private static let timesAndPlaces: Set = ["today", "tonight", "tomorrow", "morning", "afternoon", "evening", "night", "noon", "midday", "midnight",
                                              "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "home", "work", "office"]
    /// What would be left hanging without the name next to it: "1:1 with @anna", "@anna to review it", "@james' login".
    private static let hangsBefore = #"(?<![^\s(])(?:with|w/|to|for|from|by|about|of|and|or|via|is|as|like|than|cc:?|assign|ask|tell|call|ping|remind|email|mail|message|meet|thank|help|invite|onboard)[\s\#(marks)]*$"#
    private static let hangsAfter = #"^(?:['’]|[\s\#(marks)]+(?:to|and|or|is|was|has|had|needs|wants|will|should|must|says|said|asked|found|reported)\s)"#

    // MARK: Patterns, for text with single spaces

    /// Where a phrase may start and end. Never inside a word, a file name or a web address: "monday.com" is not a day.
    private static let from = #"(?<![^\s(\[,;\p{So}\x{FE0F}\#(marks)])"#
    private static let to = #"(?=$|[\s,;\p{So}\#(marks)]|[.:!?)\]"'”’…]+(?:$|[\s\#(marks)]))"#
    /// The end of the text, give or take punctuation.
    private static let nothingMore = #"[\s.!?)\#(marks)]*$"#
    private static let end = "(?=\(nothingMore))"
    /// Between two parts of a date.
    private static let gap = #"[\s,\x02]{1,3}"#

    /// "2 may be enough" is not about the 2nd of May.
    private static let month = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may(?!\s(?:be|not|have|need|come|also|still|get|go|take|want)\b)"#
        + #"|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
    private static let fullWeekday = "(sunday|monday|tuesday|wednesday|thursday|friday|saturday)"
    private static let weekdayName = "sun(?:day)?|mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs?(?:day)?)?|fri(?:day)?|sat(?:urday)?"
    private static let weekday = "(\(weekdayName))"
    private static let part = "(morning|afternoon|evening|night)"
    private static let nearDay = #"((?:the\s)?day\safter\stomorrow|tom+or+ow|tmrw|tmr|tomo|tonight|today)"#
    /// "5th", but not in "5th floor" or "2nd saturday".
    private static let nth = #"(\d{1,2})(?:st|nd|rd|th)"#
    private static let notCounting = #"(?!\s(?:of|time|floor|party|grade|class|std|standard|page|place|round|attempt|try|street|st|avenue|ave|road|cross|main|block|sector|phase"#
        + #"|sem|semester|day|week|month|quarter|year|half|row|line|draft|edition|version|gen|generation|birthday|anniversary|person|item|step|level|gate|platform|\#(weekday))\b)"#

    /// How a day is introduced.
    private static let dayLead = #"(?:(?:(?:this|the|on)\scoming|on|by|before|until|till|this|starting)\s|due:?\s?)"#
    /// "Tickets for sunday" may be a date. "Slides for monday meeting" is about the meeting, so nothing may hang off the day.
    private static let weakLead = #"(?:(?:for|from)\s(?:this\s)?)"#
    private static let nothingHangsOff = #"(?=[,;.:!?)\#(marks)]|\s[–—-]\s|\s(?:at|by|to|and|or|with|in|on|from|until|till|so|but|if|when|because)\b"#
        + #"|\#(gap)\#(anyTime)|\#(nothingMore))"#
    /// Words that make what follows something else than a date: "last friday", "the tomorrow page", "move it to monday", "Black Friday".
    /// How a day is introduced is in here too, so those words are never left behind.
    private static let notAfter = #"(?<!\b(?:to|last|past|previous|next|since|of|every|each|other|between|first|second|third|fourth|a|an|the|my|our|your|his|her|their"#
        + #"|on|by|before|until|till|this|for|from|starting|due|black|good|cyber|easter|india|usa)\s)(?<!\d(?:st|nd|rd|th)\s)"#

    /// How a time is introduced.
    private static let timeLead = #"((?:(?:starting|exactly)\s)?(?:at\s(?:about|around)|at|by|before|after|around|from|till|until|@))"#
    /// Groups: how far past, hour, separator, minutes, "a" or "p", "o'clock".
    private static let clock = #"(?:(half|quarter|\d{1,2})\spast\s)?(\d{1,2})(?:([:.]|\s(?=\d{2}\s?[ap]\.?m\b))(\d{2})(?:\s?(?:hrs?|hours)\b)?)?(?:\s?([ap])\.?m\b\.?|\s?(o['’]?\s?clock)"#
        + #"|(?!\s(?:stars?|places?|people|points?|percent|rupees|rs|dollars|times|hours|hrs|minutes|mins|different|more|of)\b))(?:\ssharp)?"#
    private static let noon = #"(?:12(?:[:.]00)?\s)?(noon|midday|midnight)"#
    /// A time that can't be anything else, and one that can only be a time next to a day.
    private static let clearTime = #"(?:\d{1,2}(?:[:.]\d{2})?\s?[ap]\.?m\b\.?|\d{1,2}:\d{2}|(?:12\s)?(?:noon|midday|midnight))"#
    private static let timeOrEnd = "(?=\(gap)\(anyTime)|\(nothingMore))"
    private static let partHour = #"(?:\s\d{1,2}\b(?![:.]\d|\s?[ap]\.?m\b))?"#
    private static let anyTime = #"(?:(?:\#(timeLead)\s?)?\#(clearTime)|\#(timeLead)\s?\#(clock)|(?:(?:in\sthe|this|at)\s)?\#(part)\#(partHour))"#

    private static let amounts: [String: Double] = [
        "a": 1, "an": 1, "half an": 0.5, "a couple of": 2, "couple of": 2, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "forty five": 45, "sixty": 60, "ninety": 90,
    ]
    /// "20 minutes", "an hour and a half", "1h30m". Groups: amount, unit, "half", minutes.
    private static let duration = #"(\d{1,3}(?:\.\d)?|"# + amounts.keys.sorted { ($1.count, $0) < ($0.count, $1) }.joined(separator: "|")
        + #")\s?(minutes?|mins?|m|hours?|hrs?|h|days?|weeks?|months?|years?)(?:\sand\sa\s(half))?(?:,?\s?(?:and\s)?(\d{1,2})\s?(?:minutes?|mins?|m))?"#

    // MARK: Dates

    private enum Rhythm { case daily, weekdays, weekly, monthly, yearly }

    private enum Part: String {
        case morning, afternoon, evening, night, tonight
        /// When it rings if no clock time is given, and when that part of the day is over. Minutes after midnight.
        var span: (start: Int, end: Int) {
            switch self {
            case .morning: (9 * 60, 12 * 60)
            case .afternoon: (14 * 60, 17 * 60)
            case .evening: (18 * 60, 21 * 60)
            case .night: (21 * 60, 24 * 60)
            case .tonight: (20 * 60, 24 * 60)
            }
        }
        var isNight: Bool { self == .night || self == .tonight }
    }

    private enum Length { case minutes(Int), days(Int), months(Int) }

    private struct Found {
        var day: Due?
        var saidToday = false
        var minutes: Int?
        /// "at 6" could be morning or evening.
        var isVague = false
        var part: Part?
        var repeats: Rhythm?
        /// "The 31st of every month", which some months don't have.
        var dayOfMonth: Int?
        var moment: Date?
        /// "10 minutes before" whatever the rest says.
        var early: Length?
    }

    private var today: Due { Due(now, hasTime: false, calendar: calendar) }

    /// Work on a copy. If two parts disagree, even a perfectly clear time could ring on the wrong day.
    private func schedule(in text: inout String, task: Bool = false) -> (Due?, Repeat) {
        var words = text, found = Found()
        // An ordinal counting weeks is not a date, even when it follows a month or comes with a time.
        if has(Self.from + #"(?:\#(Self.month)\s\#(Self.nth)\sweek|\#(Self.nth)\sweek\sof\s\#(Self.month))\b"#, in: words) { return (nil, .never) }
        let protected = hide(impossibleDates(in: words), in: &words, as: Self.impossible)
        defer { restore(protected, for: Self.impossible, in: &text) }
        if task {
            // A task has no repeat menu, so the time or start of a repeat is no deadline. One that is only mentioned, as in
            // "check that every day adds up by friday", takes nothing away from it.
            let repeating = Self.repeating
            let matches = Self.regex(Self.taskRhythm)?.matches(in: words, range: NSRange(words.startIndex..., in: words)) ?? []
            let phrases = hide(matches.compactMap { Range($0.range, in: words) }, in: &words, as: repeating)
            guard let due = findDeadline(in: &words, needsDay: !protected.isEmpty) else { return (nil, .never) }
            let link = #"(?:\#(Self.gap)(?:and|or|&|to|through|from|till|until|starting|on|at|of|the|\#(Self.weekdayName))\b){0,4}"#
            guard phrases.isEmpty || !has(#"\#(repeating)(?:\#(Self.gap)\#(Self.anyTime))?\#(link)[\s,\x02]*\x03|\x03[\s,\x02]*(?:of\s)?\#(repeating)|\#(repeating)\s(?:from|starting|until|till|through|ending)\b"#, in: words) else { return (nil, .never) }
            text = words
            restore(phrases, for: repeating, in: &text)
            return (due, .never)
        }
        findDate(in: &words, &found)
        guard protected.isEmpty || found.day != nil && found.repeats == nil else { return (nil, .never) }
        let result = settle(found)
        if result.0 != nil { text = words }
        return result
    }

    /// "31st April at 5" must never ring on the 31st or today. A separate deadline still counts,
    /// as in "check 31 June numbers by Friday".
    private func impossibleDates(in words: String) -> [Range<String.Index>] {
        guard words.contains(where: \.isNumber) else { return [] }
        var invalid = [Range<String.Index>]()
        for rule in dates {
            let pattern = Self.from + #"(?:(\#(Self.weekdayName)),?\s)?"# + rule.pattern + Self.to
            for match in Self.regex(pattern)?.matches(in: words, range: NSRange(words.startIndex..., in: words)) ?? [] {
                let groups = self.groups(of: match, in: words)
                // The extra capture for the weekday shifts the numbered groups one place.
                if let date = rule.read(Array(groups.dropFirst())), groups[1].map({ isWeekday($0, on: date) }) ?? true { continue }
                if let range = Range(match.range, in: words) { invalid.append(range) }
            }
        }
        return invalid.sorted { $0.lowerBound == $1.lowerBound ? $0.upperBound > $1.upperBound : $0.lowerBound < $1.lowerBound }
    }

    private func findDate(in text: inout String, _ found: inout Found) {
        if findHeadStart(in: &text, &found) { return }
        findRhythm(in: &text, &found)
        guard acceptsRhythm(in: &text, &found) else { found = Found(); return }
        findDelay(in: &text, &found)
        guard found.moment == nil else { return }
        if found.day == nil { findDay(in: &text, &found) }
        findTime(in: &text, &found)
    }

    /// "10 minutes before 5pm" is "by 5pm", only earlier.
    private func findHeadStart(in text: inout String, _ found: inout Found) -> Bool {
        let date = "(?:\(Self.nearDay)|\(dayRules.map(\.pattern).joined(separator: "|"))|\(Self.anyTime))"
        let before = Self.from + #"(?<!\b(?:in|after|within)\s)(?:the\s(day)|\#(Self.duration))\sbefore\s(?:the\s)?(?=\#(date)\#(Self.to))"#
        // Tried on a copy, in case the rest turns out not to be a date.
        var rest = text, later = Found()
        guard let early = cut(before, from: &rest, leaving: Self.when, { $0[1] != nil ? .days(1) : length($0[2], $0[3], $0[4], $0[5]) }) else { return false }
        rest = rest.replacingOccurrences(of: String(Self.when), with: String(Self.when) + " by ")
        findDate(in: &rest, &later)
        // Ten minutes before a day is no time at all.
        if case .minutes = early, later.minutes == nil, later.part == nil { return false }
        guard later.day != nil || later.minutes != nil || later.part != nil else { return false }
        (text, found) = (rest, later)
        found.early = early
        return true
    }

    /// “Check in 2 hours before the flight” is not two hours from now.
    private static let notBefore = #"(?!\sbefore\b(?!\s\#(clearTime)))"#
    private static let delay = from + #"(?:(?:in|after|within)\s\#(duration)(?:['’]?\stime|\sfrom\snow)?\#(notBefore)|\#(duration)\s(?:from\snow|later))"# + to

    /// "in 20 minutes", "within 3 days", "2 hours from now".
    private func findDelay(in text: inout String, _ found: inout Found) {
        switch cut(Self.delay, from: &text, leaving: Self.when, { $0[1] != nil ? length($0[1], $0[2], $0[3], $0[4]) : length($0[5], $0[6], $0[7], $0[8]) }) {
        // To the nearest minute, so that "in 1 minute" is never over before it is saved.
        case .minutes(let n): found.moment = now.addingTimeInterval(Double(n) * 60 + 30)
        case .days(let n): found.day = today.adding(days: n, calendar: calendar)
        case .months(let n): found.day = today.adding(months: n, calendar: calendar)
        case nil: break
        }
    }

    private func length(_ amount: String?, _ unit: String?, _ half: String?, _ minutes: String?) -> Length? {
        guard let amount, let unit, let count = Double(amount) ?? Self.amounts[amount] else { return nil }
        if unit.first == "h" { return .minutes(Int((count * 60).rounded()) + (half == nil ? 0 : 30) + (minutes.flatMap { Int($0) } ?? 0)) }
        guard let whole = Int(exactly: count), half == nil, minutes == nil else { return nil }
        switch unit.first {
        case "d": return .days(whole)
        case "w": return .days(whole * 7)
        case "y": return .months(whole * 12)
        default: return unit.hasPrefix("mo") ? .months(whole) : .minutes(whole)
        }
    }

    // MARK: How often

    private static let ordinal = #"(?:first|second|third|fourth|last|\d{1,2}(?:st|nd|rd|th)?)"#
    private static let every = #"(?:every|each)\s"#
    private static let workdays = #"(?:\#(every)mon(?:day)?\s?(?:to|through|-|–)\s?fri(?:day)?|mon-fri|(?:on\s)?weekdays)"#
    private static let pluralDay = #"(?:on\s)?\#(fullWeekday)s"#
    private static let frequency = #"(daily|weekly|monthly|yearly|annually|everyday)(?=\s(?:at|by|on|in|from|before|after|around|starting|until|till|\#(part)|\#(weekday)|\#(month))\b|\s[@\d]|\#(end))"#
    private static let recurrence = #"\b\#(every)(?:(?:alternate|other|\#(ordinal))\s)?(?:\#(weekday)|day|week|month|year|weekday|weekend|hour|minute|\#(part))s?\b"#
    private static let taskRhythm = from + #"(?:\#(workdays)|\#(pluralDay)|\#(frequency)|\#(recurrence))"# + to

    private func has(_ pattern: String, in text: String) -> Bool {
        Self.regex(pattern)?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private func findRhythm(in text: inout String, _ found: inout Found) {
        let every = Self.every
        func take(_ pattern: String, _ read: ([String?]) -> Found?) -> Bool {
            guard let seen = cut(Self.from + pattern + Self.to, from: &text, leaving: Self.when, read) else { return false }
            found = seen
            return true
        }
        func monthly(_ groups: [String?]) -> Found? {
            guard let day = Int(groups[1] ?? groups[2] ?? ""), (1...31).contains(day) else { return nil }
            return Found(day: nextMonthly(day), repeats: .monthly, dayOfMonth: day)
        }
        let numbered = #"(?:(?:on|by)\s(?:the\s)?(\d{1,2})(?:st|nd|rd|th)?|(?:the\s)?\#(Self.nth))"#
        _ = take(Self.workdays) { _ in Found(repeats: .weekdays) }
            || take(#"\#(numbered)(?:\sof)?\s\#(every)month"#, monthly)
            || take(#"(?:\#(every)month|monthly)\s\#(numbered)"#, monthly)
            || take(#"(?:(?:on|by)\s)?\#(every)\#(Self.nth)(?:\sof\s(?:the|every|each)\smonth|\#(Self.notCounting))"#, monthly)
            || take(#"(?:(?:on|from|starting)\s)?\#(every)(day|morning|afternoon|evening|night|weekday|weekend|week|month|year|\#(Self.weekday))s?"#) { rhythm($0[1]) }
            || take(Self.pluralDay) { rhythm($0[1]) }
            // "Weekly report" and "everyday shoes" describe things, not how often to be reminded.
            || take(Self.frequency) { rhythm($0[1]) }
    }

    /// A repeat has one start, no end and at most one chosen weekday. Check what is still there
    /// before looking for a day, or "until Friday" becomes the first Friday.
    private func acceptsRhythm(in text: inout String, _ found: inout Found) -> Bool {
        func left(_ pattern: String) -> Bool { has(pattern, in: text) }
        if left(Self.recurrence) { return false }
        guard found.repeats != nil else { return true }
        let ordinal = Self.ordinal
        if left(#"\b(?:until|till|through|ending|ends)\b|\x03\s(?:end|start)\b"#)
            || left(#"(?:\x03|\b\#(Self.weekday)s?)(?:,?\s(?:and|or|&)\s|,\s?)\#(Self.weekday)s?\b"#)
            || left(#"\b(?:\#(Self.weekday)|end|last\sday)\s(?:of\s)?\x03|\x03\s(?:on\s)?(?:the\s)?\#(ordinal)\s\#(Self.weekday)\b"#)
            || found.repeats == .monthly && left(#"\b(?:on|by)\s(?:the\s)?\#(ordinal)\s\x03|\x03\s(?:on|by)\s(?:the\s)?\#(ordinal)\b"#) { return false }
        guard left(#"\b(?:from|starting)\s(?!\#(Self.anyTime))(?:\d|\#(Self.month)\b|\#(Self.nearDay)\b|\#(Self.weekday)\b)"#) else { return true }
        var start = Found()
        findDay(in: &text, &start, starting: true)
        guard let first = start.day else { return false }
        if let day = found.day, found.repeats == .weekly, first.daysAway(from: day.startOfDay(calendar: calendar), calendar: calendar) % 7 != 0 { return false }
        if let requested = found.dayOfMonth, first.day != requested { return false }
        found.day = first
        return true
    }

    private func rhythm(_ word: String?) -> Found? {
        switch word {
        case "day", "daily", "everyday": Found(repeats: .daily)
        case "weekday": Found(repeats: .weekdays)
        case "week", "weekly": Found(repeats: .weekly)
        case "weekend": Found(day: weekend, repeats: .weekly)
        case "month", "monthly": Found(repeats: .monthly)
        case "year", "yearly", "annually": Found(repeats: .yearly)
        case let part? where Part(rawValue: part) != nil: Found(part: Part(rawValue: part), repeats: .daily)
        default: Found(day: next(weekday: word, orToday: true), repeats: .weekly)
        }
    }

    // MARK: Which day

    /// The ways to name a day, clearest first. `alone` is what has to follow when no "on" or "by" introduces it.
    private typealias DayRule = (pattern: String, alone: String, read: ([String?]) -> Due?)
    private var dates: [DayRule] {
        let isWhere = #"(?<!\b(?:page|chapter|part|step|episode|ep|lesson|phase|round|score|rated|version)\s)"#
        let isHowMuch = #"(?!\s?(?:kgs?|kilos?|g|gms?|grams?|mg|l|lt|ltrs?|lit(?:re|er)s?|ml|cups?|tsp|tbsp|spoons?|plates?|dozen|inch(?:es)?|cm|mm|km|miles?"#
            + #"|lbs?|oz|pounds?|hours?|hrs?|days?|price|off|of|marks|stars?|points?|done)\b)"#
        // "1/2 tablet" needs more evidence than "1/2/27". With no year we need "on", "by", a clock or the end.
        let fraction = #"\d{1,2}/\d{1,2}"#
        let noYear = #"(?<=\b(?:on|by)\s\#(fraction))|\#(Self.timeOrEnd)|(?<=\#(Self.anyTime)\#(Self.gap)\#(fraction))"#
        return [
            (#"(\d{4})-(\d{1,2})-(\d{1,2})"#, "", { valid($0[1], $0[2], $0[3]) }),
            (#"(\d{1,2})[-.](\d{1,2})[-.](\d{4})"#, "", { inOrder($0[1], $0[2], year: $0[3]) }),
            (#"(?:the\s(?=\d+[snrt]))?(\d{1,2})(?:st|nd|rd|th)?[\s-](?:of\s)?\#(Self.month)(?:,?[\s-](20\d\d))?"#, "", { named($0[1], $0[2], $0[3]) }),
            (#"\#(Self.month)[\s-](\d{1,2})(?:st|nd|rd|th)?(?:,?\s(20\d\d))?\#(isHowMuch)"#, "", { named($0[2], $0[1], $0[3]) }),
            // Support that is there "24/7" is not a date.
            (#"\#(isWhere)(?!24/7(?!/\d))(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2})|\#(noYear))\#(isHowMuch)"#, "", { inOrder($0[1], $0[2], year: $0[3]) }),
            (#"(?:the\s)?\#(Self.nth)(?:\sof)?\s(this|next|the)\smonth"#, "", { groups in
                let month = groups[2] == "next" ? today.adding(months: 1, calendar: calendar) : today
                return groups[2] == "next" ? valid(String(month.year), String(month.month), groups[1]) : upcoming(day: groups[1], month: nil)
            }),
            (#"(?:the\s)?\#(Self.nth)\#(Self.notCounting)(?![\s-](?:\#(Self.month)\b|(?:next|this|the)\smonth\b))"#, Self.timeOrEnd, { upcoming(day: $0[1], month: nil) }),
        ]
    }

    private var dayRules: [DayRule] {
        dates.map { (#"(?:(?:\#(Self.weekdayName)),?\s)?"# + $0.pattern, $0.alone, $0.read) } + [
            (#"next\sweek\s(?:on\s)?\#(Self.weekday)"#, "", { next(weekday: $0[1], skippingThisWeek: true) }),
            (#"\#(Self.weekday)\snext\sweek"#, "", { next(weekday: $0[1], skippingThisWeek: true) }),
            (#"(?:the\s)?next\s(week|month|weekend|\#(Self.weekday))"#, "", { groups in
                switch groups[1] {
                case "week": today.adding(days: 7, calendar: calendar)
                case "month": today.adding(months: 1, calendar: calendar)
                case "weekend": next(weekday: "sat", skippingThisWeek: true)
                default: next(weekday: groups[1], skippingThisWeek: true)
                }
            }),
            (#"(?:(?:over|during)\s)?(?:the\s)?weekend"#, Self.end, { _ in weekend }),
            // "Sunday Times" is a newspaper.
            (#"\#(Self.fullWeekday)(?!\stimes\b)"#, "", { next(weekday: $0[1]) }),
            // "sat" and "sun" are words too, so they need a time next to them or the last word.
            (#"(sun|mon|tues?|wed|thurs?|thu|fri|sat)"#, Self.timeOrEnd, { next(weekday: $0[1]) }),
        ]
    }

    private var dayPattern: String { "(?:\(Self.nearDay)|\(dayRules.map(\.pattern).joined(separator: "|")))" }

    private func findDay(in text: inout String, _ found: inout Found, starting: Bool = false) {
        // "From" introduces a repeat’s start even when the title comes after the date.
        let lead = starting ? #"(?:from|starting)\s"# : ""
        let rules = dayRules, days = dayPattern
        func take<T>(_ pattern: String, _ read: ([String?]) -> T?) -> T? {
            guard let (range, value) = look(for: Self.from + Self.notAfter + lead + pattern, in: text, read) else { return nil }
            // "25 dec to 2 jan" starts on the 25th. The words stay, because there is nowhere else to keep the end.
            let isRange = look(for: "^" + Self.dash + days + Self.to, in: String(text[range.upperBound...])) { _ in true } != nil
            if !isRange { remove(range, from: &text, leaving: Self.when) }
            return value
        }
        // "Today" and "tomorrow" nearly always say when, even in "today get slides ready for friday".
        if let word = take(Self.dayLead + "{0,3}" + Self.nearDay + Self.to, { $0[1] }) ?? take(Self.weakLead + Self.nearDay + Self.to + Self.nothingHangsOff, { $0[1] }) {
            found.day = today.adding(days: word.contains("after") ? 2 : word.hasPrefix("tod") || word == "tonight" ? 0 : 1, calendar: calendar)
            found.saidToday = word == "today"
            if word == "tonight" { found.part = .tonight }
            return
        }
        // One introduced by "on" or "by" beats one that is only mentioned: "discuss sunday plan on friday".
        for (before, after) in [(Self.dayLead + "{1,3}", ""), (Self.weakLead, Self.nothingHangsOff), ("", nil)] {
            for rule in rules {
                guard let day = take(before + rule.pattern + (after ?? rule.alone) + Self.to, rule.read) else { continue }
                found.day = day
                return
            }
        }
    }

    // MARK: What time

    private func findTime(in text: inout String, _ found: inout Found) {
        if let start = startOfRange(in: text) { (found.minutes, found.isVague) = start }
        else if let word = takeNoon(from: &text) {
            found.minutes = word == "midnight" ? 0 : 12 * 60
            // Friday's midnight is the one at the end of friday.
            if word == "midnight", found.part != .tonight { found.part = .night }
        } else if let time = takeClock(from: &text) { (found.minutes, found.isVague) = time }

        if found.part == nil { findPart(in: &text, &found) }
        // A bare number is enough just after "tonight", "tomorrow morning" or "every evening".
        if found.part != nil, found.minutes == nil,
           let (range, groups) = look(for: #"\x03[\s,\x02]+(?:\#(Self.timeLead)\s?)?"# + Self.clock + Self.to, in: text, { $0 }) {
            guard let time = readClock(groups, .besidePart) else { found = Found(); return }
            remove(range, from: &text, leaving: Self.when)
            (found.minutes, found.isVague) = time
        }
    }

    private func findPart(in text: inout String, _ found: inout Found) {
        let introduced = Self.from + #"(?<!\b(?:from|since|of|to)\s)(in\sthe|this|at(?=\snight)|(?:by|before|till|until)(?:\sthe)?)\s"# + Self.part + Self.to
        if let word = cut(#"\x03[\s,\x02]*(?:(?:in\sthe|this|at|by|before)\s)?"# + Self.part + Self.to, from: &text, leaving: Self.when, { $0[1] }) {
            found.part = Part(rawValue: word)
        } else if let (lead, word) = cut(introduced, from: &text, leaving: Self.when, { groups in groups[1].flatMap { lead in groups[2].map { (lead, $0) } } }) {
            found.part = Part(rawValue: word)
            if lead == "this", found.day == nil { found.day = today }
        } else if let word = cut(Self.from + Self.part + #"(?=\s\#(Self.clock)\#(Self.to))"#, from: &text, leaving: Self.when, { $0[1] }) {
            found.part = Part(rawValue: word)
        }
    }

    /// "3-4pm" or "from 10:00 to 11:30". The start is what matters, and the words stay, because there is nowhere else to keep the end.
    private func startOfRange(in text: String) -> (Int, Bool)? {
        let lead = Self.from + #"(?:(?:at|from|between)\s)?"#, dash = #"\s?(?:-|–|—|to|till|until|and)\s?"#, half = #"\s?([ap])\.?m\b\.?"#
        if let (_, start) = look(for: lead + #"(\d{1,2})(?:[:.](\d{2}))?(?:\#(half))?\#(dash)(\d{1,2})(?:[:.](\d{2}))?\#(half)"# + Self.to, in: text, { g -> Int? in
            guard let from = minutes(g[1], g[2], g[3] ?? g[6]), let to = minutes(g[4], g[5], g[6]) else { return nil }
            // In "11-1pm" the start is in the other half of the day.
            return g[3] == nil && from >= to ? (from + 720) % 1440 : from
        }) { return (start, false) }
        return look(for: lead + #"(\d{1,2}):(\d{2})\#(dash)(\d{1,2}):(\d{2})"# + Self.to, in: text, { g -> (Int, Bool)? in
            guard let from = minutes(g[1], g[2], nil), let to = minutes(g[3], g[4], nil) else { return nil }
            return (from, from >= 60 && to < 13 * 60 && g[1]?.first != "0")
        })?.1
    }

    /// nil when there is no such time. `half` is "a", "p", or nil for a 24-hour clock.
    private func minutes(_ hour: String?, _ minute: String?, _ half: String?) -> Int? {
        guard let hour = Int(hour ?? ""), let minute = Int(minute ?? "0"), minute < 60 else { return nil }
        guard let half else { return hour < 24 ? hour * 60 + minute : nil }
        return (1...12).contains(hour) ? (hour % 12 + (half == "p" ? 12 : 0)) * 60 + minute : nil
    }

    private func takeNoon(from text: inout String) -> String? {
        let lead = "(?:\(Self.timeLead)\\s)"
        // Bare, it has to be next to the day or at either end: nobody buys "midnight blue" paint at midnight.
        for pattern in [#"\x03[\s,\x02]*\#(lead)?\#(Self.noon)"# + Self.to, Self.from + #"\#(lead)?\#(Self.noon)[\s,\x02]*(?:on\s)?\x03"#, Self.from + lead + Self.noon + Self.to,
                        Self.from + "(?=12)" + Self.noon + Self.to, #"^[\s\#(Self.marks)]*"# + Self.noon + Self.to, Self.from + Self.noon + Self.end] {
            if let word = cut(pattern, from: &text, leaving: Self.when, { $0.last ?? nil }) { return word }
        }
        return nil
    }

    private enum Place { case nextToDay, introduced, besidePart, alone }

    private func takeClock(from text: inout String) -> (Int, Bool)? {
        let lead = Self.timeLead, clock = Self.clock, isPart = #"(?=\s(?:in\sthe\s\#(Self.part)|at\snight)"# + Self.to + ")"
        let places: [(Place, String)] = [
            (.nextToDay, #"\x03[\s,\x02]*(?:\#(lead)\s?)?\#(clock)"# + Self.to),
            (.nextToDay, Self.from + #"(?<!\bto\s)(?:\#(lead)\s?)?\#(clock)[\s,\x02]*(?:on\s)?\x03"#),
            // "look at 3 flats"
            (.introduced, Self.from + #"(?<!\b(?:look|looks|looking|looked|good|bad)\s)\#(lead)\s?\#(clock)"# + Self.to),
            // "5 in the evening", but not "a table for 4 in the evening"
            (.besidePart, Self.from + #"(?<!\b(?:for|of|to|with|page|chapter|room|gate)\s)()"# + clock + isPart),
            (.alone, Self.from + #"(?<!\b(?:to|since|than)\s)()"# + clock + Self.to),
        ]
        for (place, pattern) in places {
            if let time = cut(pattern, from: &text, leaving: Self.when, { readClock($0, place) }) { return time }
        }
        return nil
    }

    /// Groups: how it was introduced, and those of `clock`.
    private func readClock(_ g: [String?], _ place: Place) -> (Int, Bool)? {
        let past = g[2].map { $0 == "half" ? "30" : $0 == "quarter" ? "15" : $0 }
        guard past == nil || g[5] == nil, let time = minutes(g[3], past ?? g[5], g[6]) else { return nil }
        if g[6] != nil { return (time, false) }
        // Without am or pm, "9" and "5.20" are only times when something says so: "at 9", "tomorrow by 5.20".
        let lead = g[1] ?? "", isAt = lead == "@" || lead.split(separator: " ").contains("at")
        let isNextToDay = place == .nextToDay && (!lead.isEmpty || (g[4] == "." && time % 15 == 0))
        guard past != nil || g[4] == ":" || g[7] != nil || isAt || isNextToDay || place == .besidePart else { return nil }
        return (time, (60..<13 * 60).contains(time) && g[3]?.first != "0")
    }

    // MARK: Deadlines

    /// A task often mentions a day without being due then ("fix the tomorrow page"), so it has to say "by" or end with the date.
    private func findDeadline(in text: inout String, needsDay: Bool) -> Due? {
        var found = Found()
        if findHeadStart(in: &text, &found) { return needsDay && found.day == nil ? nil : settle(found).0 }
        let (gap, time) = (Self.gap, Self.anyTime), by = #"(?:by|before|until|till)\s"#
        // "Session expires after 30 minutes" is about the session, so only days and longer count.
        let inDays = #"in\s\#(Self.duration)(?<=days|day|weeks|week|months|month|years|year)"#
        let day = "(?:\((["tonight" + Self.partHour, Self.nearDay, inDays] + dayRules.map(\.pattern)).joined(separator: "|")))"
        let onDay = #"(?:(?:on|by|this|coming)\s){0,2}\#(day)"#
        let at = #"(?:(?:at|around)\s|@\s?)(?:(?:about|around)\s)?(?:\#(Self.clearTime)|\#(Self.clock))"#
        // "by friday 5pm", "by 5pm on friday" and "friday by 5pm". Looking for the "by" first saves trying every word.
        let introduced = Self.from + "(?=[^\\n]{0,60}\\b\(by))" + Self.notAfter
            + #"(?:\#(by)\#(onDay)(?:\#(gap)\#(time)){0,2}|(?:\#(onDay)\#(gap))?\#(by)\#(time)(?:\#(gap)\#(time))?(?:\#(gap)\#(onDay))?)"# + Self.to
        let last = Self.from + Self.notAfter
            + #"(?:(?:(?:on|for|this|coming)\s|due:?\s?){0,2}\#(day)(?:\#(gap)\#(time)){0,2}|(?:\#(at)|\#(Self.clearTime))\#(gap)\#(onDay)(?:\#(gap)\#(time))?|\#(at)(?:\#(gap)\#(time))?)"# + Self.end
        func understand(_ groups: [String?]) -> Due? { understood(groups[0] ?? "", needsDay: needsDay) }
        return cut(introduced, from: &text, leaving: Self.when, understand) ?? cut(last, from: &text, last: 200, leaving: Self.when, understand)
    }

    /// The date in a phrase, but only when every word of it made sense.
    private func understood(_ phrase: String, needsDay: Bool) -> Due? {
        var words = phrase, found = Found()
        findDate(in: &words, &found)
        if needsDay && found.day == nil { return nil }
        return words.contains { $0.isLetter || $0.isNumber } ? nil : settle(found).0
    }

    // MARK: Adding it up

    /// Combines what was found into one date.
    private func settle(_ found: Found) -> (Due?, Repeat) {
        if let moment = found.moment { return (Due(moment, hasTime: true, calendar: calendar), .never) }
        guard found.day != nil || found.minutes != nil || found.part != nil || found.repeats != nil else { return (nil, .never) }
        var due = found.day ?? today
        if let minutes = minutes(for: found, on: due) {
            due = due.adding(days: minutes / 1440, calendar: calendar)
            due.minutes = minutes % 1440
        }
        switch found.early {
        case .minutes(let n): due = Due(due.date(calendar: calendar) - Double(n) * 60, hasTime: true, calendar: calendar)
        case .days(let n): due = due.adding(days: -n, calendar: calendar)
        case .months(let n): due = due.adding(months: -n, calendar: calendar)
        case nil: break
        }
        if found.repeats == .weekdays { while !calendar.isWorkday(due.startOfDay(calendar: calendar)) { due = due.adding(days: 1, calendar: calendar) } }
        let repeats: Repeat = switch found.repeats {
        case .daily: .daily
        case .weekdays: .weekdays
        case .weekly: .weekly
        case .monthly: .monthly(day: found.dayOfMonth ?? due.day)
        case .yearly: .yearly(month: due.month, day: due.day)
        case nil: .never
        }
        // "Every friday at 9", said on a friday at 10, starts next week.
        if due.isLate(at: now, calendar: calendar), let next = repeats.next(after: due, now: now, calendar: calendar) { due = next }
        return (due, repeats)
    }

    /// Minutes after midnight on that day. 1440 and up is the day after, as in "tonight at 1".
    private func minutes(for found: Found, on day: Due) -> Int? {
        let isToday = day.daysAway(from: now, calendar: calendar) == 0
        func isAhead(_ minutes: Int) -> Bool { var due = day; due.minutes = minutes; return !due.isLate(at: now, calendar: calendar) }

        var result: Int
        if var said = found.minutes {
            if found.isVague {
                let early = said % 720, late = early + 720
                switch found.part {
                case .morning: said = early
                case .afternoon, .evening: said = late
                case .night, .tonight: said = early >= 5 * 60 ? late : early
                // Whichever comes round first.
                case nil where isToday && found.repeats == nil: said = isAhead(early) ? early : isAhead(late) || found.day != nil ? late : early
                // On another day, or every day, "at 6" means the evening and "at 9" the morning. "At 12" is noon.
                case nil: said = early < 7 * 60 ? late : early
                }
            }
            // The small hours of a night are already the next day, unless we are in them.
            if found.saidToday || found.part?.isNight == true, said < 5 * 60, !(isToday && isAhead(said)) { said += 1440 }
            result = said
        } else if let part = found.part {
            result = part.span.start
            // "This evening", said at half past seven, is an hour from now rather than an hour and a half ago.
            if isToday, found.day != nil, found.repeats == nil, !isAhead(result), let clock = Due(now, hasTime: true, calendar: calendar).minutes {
                return clock < part.span.end ? clock + 60 : result + 1440
            }
        } else { return nil }
        // A time that has already gone by today means tomorrow, unless "today" was said.
        if found.day == nil, result < 1440, !isAhead(result) { result += 1440 }
        return result
    }

    // MARK: Days

    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    private func isWeekday(_ name: String, on date: Due) -> Bool {
        Self.weekdays.firstIndex(of: String(name.prefix(3))) == calendar.component(.weekday, from: date.startOfDay(calendar: calendar)) - 1
    }

    private func next(weekday name: String?, skippingThisWeek: Bool = false, orToday: Bool = false) -> Due? {
        guard let name, let target = Self.weekdays.firstIndex(of: String(name.prefix(3))) else { return nil }
        let current = calendar.component(.weekday, from: now) - 1
        var days = (target - current + 7) % 7
        if days == 0, !orToday { days = 7 }
        if skippingThisWeek {
            // "Next Friday" is the one in next week, counting weeks from Monday.
            let sinceMonday = (current + 6) % 7, targetFromMonday = (target + 6) % 7
            days = 7 - sinceMonday + targetFromMonday
        }
        return today.adding(days: days, calendar: calendar)
    }

    /// Saturday, or today when the weekend is already here.
    private var weekend: Due? { calendar.isWorkday(now) ? next(weekday: "sat") : today }

    private func valid(_ year: String?, _ month: String?, _ day: String?) -> Due? {
        guard let y = Int(year ?? ""), let m = Int(month ?? ""), let d = Int(day ?? ""), (2000...2200).contains(y), (1...12).contains(m), d >= 1 else { return nil }
        let parts = DateComponents(year: y, month: m, day: d)
        guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == d, calendar.component(.month, from: date) == m else { return nil }
        return Due(year: y, month: m, day: d)
    }

    /// 3/4 or 3/4/26, read the way this country writes it.
    private func inOrder(_ first: String?, _ second: String?, year: String?) -> Due? {
        let order = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "d/M"
        let dayFirst = (order.firstIndex(of: "d") ?? order.startIndex) < (order.firstIndex(of: "M") ?? order.endIndex)
        let (day, month) = dayFirst ? (first, second) : (second, first)
        guard let year else { return Int(month ?? "").flatMap { upcoming(day: day, month: $0) } }
        return valid(year.count == 2 ? "20" + year : year, month, day)
    }

    private func named(_ day: String?, _ month: String?, _ year: String?) -> Due? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let index = months.firstIndex(of: String((month ?? "").prefix(3))) else { return nil }
        return year == nil ? upcoming(day: day, month: index + 1) : valid(year, String(index + 1), day)
    }

    /// The next time this day comes round. Without a month, this month or the first one after it that has such a day.
    private func upcoming(day: String?, month: Int?) -> Due? {
        let today = self.today
        for ahead in 0..<(month == nil ? 12 : 9 * 12) {
            let total = today.month - 1 + ahead
            let (y, m) = (today.year + total / 12, total % 12 + 1)
            if let month, m != month { continue }
            if let due = valid(String(y), String(m), day), due.daysAway(from: now, calendar: calendar) >= 0 { return due }
        }
        return nil
    }

    /// The same, but the last day stands in when a month is too short, which is also how a monthly reminder goes on.
    private func nextMonthly(_ day: Int) -> Due? {
        let before = today.adding(months: -1, calendar: calendar)
        var due = Repeat.monthly(day: day).next(after: before, calendar: calendar)
        if let this = due, this.daysAway(from: now, calendar: calendar) < 0 { due = Repeat.monthly(day: day).next(after: this, calendar: calendar) }
        return due
    }

    // MARK: Text

    /// One space between words. Line breaks stay.
    private static func singleSpaced(_ text: String) -> String { replace(#"[ \t]+"#, in: text, with: " ") }

    private func tidy(_ text: String, or original: String) -> String {
        let hasGaps = text.contains(where: Self.isMark)
        let result = (hasGaps ? closeGaps(text) : text).trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing, or the "6" that is left of "friday 6", says less than what was typed.
        let said = result.filter { $0.isLetter || $0.isNumber }
        if said.isEmpty || (said.count < 3 && said.allSatisfy(\.isNumber)) { return original.trimmingCharacters(in: .whitespacesAndNewlines) }
        return hasGaps ? capitalised(result) : result
    }

    /// Joins what is left around everything that was taken out. The rest stays as typed.
    private func closeGaps(_ text: String) -> String {
        let mark = "[\(Self.marks)]", loose = #"[ \t,;:–—-]"#, one = String(Self.gone)
        let steps = [
            // Brackets with nothing left in them, and gaps next to each other, count as one gap.
            (#"[(\[](?:[ \t,;]*\#(mark))+[ \t]*[)\]]"#, one),
            (#"\#(mark)(?:\#(loose)*\#(mark))+"#, one),
            // A line that held nothing else goes altogether.
            (#"\r?\n[ \t]*\#(mark)[ \t]*(?=[\r\n]|$)"#, ""),
            // At the start of a line, with the comma or dash that followed it.
            (#"(?m)^([ \t]*)\#(mark)[ \t]*(?:[,;]+|[:.–—-]+(?=[ \t]|$))?[ \t]*"#, "$1"),
            // At the end of a line or in front of punctuation, with the comma or dash that led up to it.
            (#"(?<!\#(loose))\#(loose)*\#(mark)(?=[ \t]*(?:$|[\r\n.!?,;:)\]])|[ \t]+[–—-][ \t])"#, ""),
            (#"(?<![ \t])[ \t]*\#(mark)[ \t]*"#, " "),
        ]
        return steps.reduce(text) { Self.replace($1.0, in: $0, with: $1.1) }
    }

    /// Starts with a capital, unless the first word has its own way of being written: "iPhone", "main.swift", "https://…".
    private func capitalised(_ text: String) -> String {
        let word = text.prefix { !$0.isWhitespace }
        let isPlain = word.allSatisfy { $0.isLowercase || "'’-,;:.!?".contains($0) } && !word.dropLast().contains { ".:!?".contains($0) }
        return isPlain ? text.prefix(1).uppercased() + text.dropFirst() : text
    }
}

private extension Due {
    /// The same day some months on, or the last one when that month is shorter.
    func adding(months: Int, calendar: Calendar) -> Due {
        guard let moved = calendar.date(byAdding: .month, value: months, to: startOfDay(calendar: calendar)) else { return self }
        var result = Due(moved, hasTime: false, calendar: calendar)
        result.minutes = minutes
        return result
    }
}

/// All-day ends name the last day, just as somebody writes it. A timed end is an instant.
extension QuickParse {
    public struct Event: Sendable, Titled {
        public var title: String, place: String
        public var start: Due, end: Due
        public var repeats: Repeat
        /// A clock time alone cannot tell the two occurrences of 1:30 apart on a 25-hour day.
        public var elapsedMinutes: Int?
        public var preview: Parsed { Parsed(title: title, due: start, repeats: repeats) }
    }

    public func event(_ text: String) -> Event { readingEnds(of: text, readEvent) }

    private static let dash = #"\s?(?:to|till|until|through|–|—|-)\s?"#
    private static let rangeLead = from + notAfter + #"(?:(?:from|on)\s)?"#
    private static let number = #"(\d{1,2})(?:st|nd|rd|th)?"#, year = #"(?:,?\s(20\d\d))?"#
    /// “25 to 27 Dec” can't be anything else, whatever comes before it. “Call with May 3-4 pm” is about a person.
    private static let dayFirst = from + #"(?:(?:from|on|for)\s)?\#(number)(?:\s\#(month))?\#(dash)\#(number)\s\#(month)"# + year + to
    /// In “25 Dec 3-5” both numbers could be hours. “Hall 2 Dec 25-27 2026” still names three days.
    private static let smallHour = #"(?:0?[1-9]|1[0-2])"#
    /// A room or a gate can have a number of its own, even before “Jan 5-7”.
    private static let numbered = #"\b(?:room|hall|gate|terminal|studio|phase|level|round|group|block|tower|lab|bay|hotel)\s"#
    private static let afterNumber = #"(?!(?<!\#(numbered)\d{1,2}\s)(?<=\b(?:[12]?\d|3[01])\s)\p{L}+\s\#(smallHour)\#(dash)\#(smallHour)\b(?!,?\s20\d\d))"#
    private static let monthFirst = rangeLead + afterNumber + #"\#(month)\s\#(number)\#(dash)(?:\#(month)\s)?\#(number)(?!\s[ap]\.?m\b)"# + year + to
    private static let namedTime = #"(?:12(?:[:.]00)?\s)?(?:noon|midday|midnight)\b"#
    private static let time = #"(\#(namedTime)|\d{1,2})(?::(\d{2}))?(?:\s?([ap])\.?m\b\.?)?"#
    /// “Friday 9-5 with Sam” names hours. “Friday 3-5 pages” doesn’t.
    private static let afterDay = #"(?<=\b(?:\#(weekdayName)|today|tom{1,2}or{1,2}ow|tmrw|tmr|tomo|tonight|\d{1,2}/\d{1,2}|\d{4}-\d{1,2}-\d{1,2}|on\s\d{1,2}\s\#(month))\s)"#
    private static let endOfHours = #"(?=\#(end)|[,;]|\s(?:[-–—(]|(?:with|at|about|for|on|in|every|each)\b))"#
    /// A bare number before noon needs a lead or a day, or “Terminal 2 until noon” loses its 2.
    private static let beforeNoon = #"\d{1,2}\#(dash)\#(namedTime)"#
    /// “With May 9 to noon next Tuesday” names a person and a day of its own.
    private static let afterPerson = #"(?<=\bwith\s[\p{L}\p{M}]{1,40}\s)(?=\#(beforeNoon)\s(?:\#(nearDay)|(?:next\s)?\#(weekday))\b)"#
    /// Otherwise one end must have minutes or an am or pm.
    private static let pair = from + #"(?=\d|at|from|@|mid|noon)(?:(?:at|from|@)\s?|\#(afterPerson)|\#(afterDay)(?=\#(beforeNoon)|\d{1,2}\#(dash)\d{1,2}\#(endOfHours))"#
        + #"|(?<=\b(?:\d{1,2}\s\#(month)|\#(month)\s\d{1,2})\s)(?=\#(beforeNoon))"#
        + #"|(?!\#(beforeNoon)|\d{1,2}\#(dash)\d{1,2}\#(to)(?!\s[ap]\.?m\b)))\#(time)\#(dash)\#(time)"# + to
    private static let until = from + #"(?:till|until)\s"#
    private static let lengthOfEvent = from + #"for\s"# + duration + to
    /// Rhythms that Verso can't set. Whatever limits them must not become the length of one event.
    private static let unit = #"(?:day|weekday|weekend|week|month|year|hour|minute|\#(part)|\#(weekday))s?"#
    private static let otherRhythm = #"\b(?:(?:(?:every|each)\s(?:\w+\s)?|alternate\s|per\s)\#(unit)|fortnightly|biweekly|(?:once|twice|thrice|times)\s(?:a|an|per|every|each|in)\s\#(unit))\b"#
    private static let adverbs = ["daily": "every day", "everyday": "every day", "weekly": "every week", "monthly": "every month", "yearly": "every year", "annually": "every year"]
    /// “The daily for 15 minutes” names a meeting. “Walk daily for 15 minutes” repeats.
    private static let adverb = from + #"(?<!\b(?:the|a|an|my|our|your|with)\s)(?:\#(frequency)|(?:\#(adverbs.keys.sorted().joined(separator: "|")))(?=,?\s(?:(?:with|until|till)\b|for\s\#(duration)\#(to))))"# + to

    /// In “25 to 27 Dec” and “Jan 5-10” one month does for both days.
    private func takeDays(from words: inout String) -> (Due, Due)? {
        func span(_ start: String?, _ month: String?, _ end: String?, _ until: String?, _ year: String?) -> (Due, Due)? {
            guard let first = named(start, month ?? until, year), var last = named(end, until ?? month, String(first.year)) else { return nil }
            if last.month < first.month, year == nil, let next = named(end, until, String(first.year + 1)) { last = next }
            return first <= last ? (first, last) : nil
        }
        if let dates = cut(Self.dayFirst, from: &words, leaving: Self.when, { span($0[1], $0[2], $0[3], $0[4], $0[5]) })
            ?? cut(Self.monthFirst, from: &words, leaving: Self.when, { span($0[2], $0[1], $0[4], $0[3], $0[5]) }) { return dates }

        let day = dayPattern
        let range = Self.rangeLead + #"(?<first>\#(day))\#(Self.dash)(?<last>\#(day))"# + Self.to
        guard let match = Self.regex(range)?.firstMatch(in: words, range: NSRange(words.startIndex..., in: words)),
              let whole = Range(match.range, in: words), let left = Range(match.range(withName: "first"), in: words),
              let right = Range(match.range(withName: "last"), in: words),
              let first = understood(String(words[left]), needsDay: true), !first.hasTime,
              var last = understood(String(words[right]), needsDay: true), !last.hasTime else { return nil }
        if last < first, has("^" + Self.weekday + "$", in: String(words[right])) { last = last.adding(days: 7, calendar: calendar) }
        guard first <= last else { return nil }
        remove(whole, from: &words, leaving: Self.when)
        return (first, last)
    }

    private func readEvent(_ text: String) -> Event {
        let line = Self.singleSpaced(text.filter { !Self.isMark($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
        var (before, place, after) = findPlace(in: line)
        // In “at Cafe Zoe tomorrow about 1pm” the “about” goes with the hour.
        if !after.isEmpty {
            place = Self.replace(#"\sabout$"#, in: place, with: "")
            after = Self.replace(#"\sabout(?=\s\#(Self.clearTime)\#(Self.endOfHours))"#, in: after, with: "")
        }
        func read(_ words: String, at place: String) -> Event {
            var event = readSchedule(of: words)
            event.place = place
            event.title = tidy(event.title, or: text)
            return event
        }
        let event = read(before + after, at: place)
        // “Lunch at Cafe Zoe with Anna” is lunch with Anna, at Cafe Zoe.
        guard let company = place.firstRange(of: /\s(?:with|about|at\s(?:least|most))(?=\s|$)/.ignoresCase()) else { return event }
        let nicer = read(before + place[company.lowerBound...] + after, at: String(place[..<company.lowerBound]))
        func words(_ event: Event) -> [String] {
            "\(event.title) \(event.place)".lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).sorted()
        }
        // It may look nicer, but never at the price of another day, hour, length or repeat, or of a word.
        let isSame = (nicer.start, nicer.end, nicer.elapsedMinutes) == (event.start, event.end, event.elapsedMinutes) && nicer.repeats == event.repeats && words(nicer) == words(event)
        return isSame && nicer.place.contains(where: \.isLetter) ? nicer : event
    }

    private func readSchedule(of line: String) -> Event {
        var words = line
        // “Fri” needs a time beside it. Tell the scheduler before the range or length disappears.
        let afterTime = #"(?:\#(Self.pair)|\#(Self.clearTime))(?:\s\#(Self.lengthOfEvent))?[,;]?\s(?!\#(Self.fullWeekday)\b)"#
        let coming = #"(?<!\b(?:on|this|the)\s)(?=coming\s)"#
        let lead = Self.from + #"(?:\#(afterTime)|\#(coming))(?=(?:coming\s)?\#(Self.weekday)\#(Self.to))"#
        // Tag the added “on” so restoring it can never take a word out of the title.
        let introduction = String(Self.label) + "on "
        if has(#"\b(?:coming|\#(Self.weekday))\b"#, in: words), let (range, _) = look(for: lead, in: words, { _ in true }) {
            words.insert(contentsOf: introduction, at: range.upperBound)
        }
        // Removing the place can put “daily” next to its limit. Expand it before that limit is hidden.
        var often: (typed: String, phrase: String)?
        let specific = #"\b(?:\#(Self.recurrence)|\#(Self.workdays)|\#(Self.pluralDay))\b"#
        if let (range, phrase) = look(for: Self.adverb, in: words, { Self.adverbs[$0[0] ?? ""] }), !has(specific, in: words) {
            often = (String(words[range]), phrase)
            words.replaceSubrange(range, with: phrase)
        }
        var event = eventTime(in: &words)
        // What wasn't understood stays as typed.
        event.title = event.title.replacing(introduction, with: "")
        if let often { event.title = event.title.replacing(often.phrase, with: often.typed, maxReplacements: 1) }
        return event
    }

    /// Verso can't save a last occurrence. Keep that request visible without stretching each meeting over weeks.
    private func hideRepeatLimits(in words: inout String, through: String, repeating: Bool) -> [String] {
        let until = look(for: through, in: words) { _ in true }
        let duration = look(for: Self.lengthOfEvent, in: words) { g -> Bool? in
            switch length(g[1], g[2], g[3], g[4]) {
            case .days: return true
            case .minutes(let n) where n > 1440: return true
            default: return nil
            }
        }
        let ranges = [until?.0, duration?.0].compactMap { $0 }.sorted { $0.lowerBound < $1.lowerBound }
        guard !ranges.isEmpty else { return [] }
        var masked = words
        // Keep the space between two limits. Adjacent labels would be joined.
        let limits = hide(ranges, in: &masked, as: Self.repeating)
        var probe = masked, found = Found()
        findRhythm(in: &probe, &found)
        guard repeating || found.repeats != nil || has(Self.otherRhythm, in: probe) else { return [] }
        words = masked
        return limits
    }

    private func eventTime(in words: inout String, repeating: Bool = false) -> Event {
        let through = Self.until + dayPattern + Self.to
        let limits = hideRepeatLimits(in: &words, through: through, repeating: repeating)
        if limits.isEmpty, !has(Self.taskRhythm, in: words), let (first, last) = takeDays(from: &words) {
            return result(first, last, .never)
        }

        func result(_ start: Due, _ end: Due, _ repeats: Repeat) -> Event {
            var title = words
            restore(limits, for: Self.repeating, in: &title)
            return Event(title: title, place: "", start: start, end: end, repeats: repeats)
        }
        func appointment(_ start: Due, _ repeats: Repeat, minutes: Int = 60) -> Event {
            guard start.hasTime else { return result(start, start, repeats) }
            let end = Due(start.date(calendar: calendar) + Double(minutes) * 60, hasTime: true, calendar: calendar)
            var event = result(start, end, repeats)
            event.elapsedMinutes = minutes
            return event
        }

        var finish: Int?, vague = false, duration: Int?, days: Int?
        let original = words
        var inserted: String?
        func fallback() -> Event {
            words = original
            let (due, repeats) = schedule(in: &words)
            return appointment(due ?? today, repeats)
        }
        let lastDay = cut(through, from: &words, leaving: Self.gone) { groups -> Due? in
            guard let phrase = groups[0], let day = understood(phrase, needsDay: true), !day.hasTime else { return nil }
            return day
        }
        // Keep “midnight” as a start. The scheduler knows it belongs to the end of the named day.
        func ending(_ hour: String?, _ minute: String?, _ half: String?) -> (Int, Bool)? {
            if let hour, hour.last?.isLetter == true { return (hour.hasSuffix("midnight") ? 0 : 720, false) }
            guard let value = minutes(hour, minute, half) else { return nil }
            return (value, half == nil && hour?.first != "0" && (60..<780).contains(value))
        }
        if let (range, times) = look(for: Self.pair, in: words, { g -> (start: String, end: Int, vague: Bool)? in
            let a = Array(g.suffix(6).prefix(3)), b = Array(g.suffix(3))
            guard let hour = a[0], let (end, vague) = ending(b[0], b[1], b[2]) else { return nil }
            if hour.last?.isLetter == true { return ("at " + hour, end, vague) }
            // Only an ambiguous start borrows am or pm from the end.
            let explicit = hour.first == "0" || (Int(hour) ?? 0) > 12
            let suffix = b[0]?.last?.isLetter == true ? (end == 0 ? "a" : "p") : b[2]
            let half = a[2] ?? (explicit ? nil : suffix)
            guard var start = minutes(hour, a[1], half), start != end else { return nil }
            if a[2] == nil, half != nil, start > end { start = (start + 720) % 1440 }
            let h = start / 60, m = start % 60
            if half != nil {
                let clock = String(format: "%d:%02d", h % 12 == 0 ? 12 : h % 12, m) + (h < 12 ? "am" : "pm")
                return ("at " + clock, end, vague)
            }
            return (String(format: !explicit && end < 780 ? "at %d:%02d" : "at %02d:%02d", h, m), end, vague)
        }) {
            inserted = times.start
            words.replaceSubrange(range, with: times.start)
            (finish, vague) = (times.end, times.vague)
        } else if let (range, t) = look(for: Self.until + Self.time + Self.to, in: words, { ending($0[1], $0[2], $0[3]) }) {
            remove(range, from: &words, leaving: Self.gone)
            (finish, vague) = t
        } else if let (range, g) = look(for: Self.lengthOfEvent, in: words, { $0 }) {
            switch length(g[1], g[2], g[3], g[4]) {
            case .minutes(let n) where n > 0: duration = n
            // With one limit hidden, another belongs to a second rhythm.
            case .days(let n) where n > 0 && limits.isEmpty: days = n
            default: break
            }
            if duration != nil || days != nil { remove(range, from: &words, leaving: Self.gone) }
        }
        let (scheduled, repeats) = schedule(in: &words)
        var due = scheduled
        // An unsupported repeat may still have a separate appointment after it, “with Priya 6pm”.
        if due == nil, let limit = words.lastIndex(of: Self.repeating), has(Self.otherRhythm, in: words) {
            let rest = words.index(after: limit)...
            var tail = String(words[rest])
            if !has(#"^\s*(?:\#(Self.anyTime)|from|starting)\#(Self.to)"#, in: tail),
               case let (time?, .never) = schedule(in: &tail), time.hasTime {
                due = time
                words.replaceSubrange(rest, with: tail)
            }
        }
        // A conflicting date or rhythm may have left the substitute time in the title.
        if let inserted, words.contains(inserted) { return fallback() }
        var start = due ?? today
        if let lastDay { return !start.hasTime && start <= lastDay ? result(start, lastDay, repeats) : fallback() }
        if let days { return result(start, start.adding(days: start.hasTime ? days : days - 1, calendar: calendar), repeats) }
        if !start.hasTime, duration != nil || finish != nil {
            start.minutes = start == today ? Due(now, hasTime: true, calendar: calendar).minutes : Due.defaultMinutes
        }
        if let duration { return appointment(start, repeats, minutes: duration) }
        if let minute = start.minutes, var finish {
            if vague {
                finish %= 720
                if finish <= minute { finish += 720 }
                if finish <= minute { finish += 720 }
            }
            if finish <= minute { finish += 1440 }
            var end = start.adding(days: finish / 1440, calendar: calendar)
            end.minutes = finish % 1440
            guard end.date(calendar: calendar) > start.date(calendar: calendar) else { return fallback() }
            return result(start, end, repeats)
        }
        return appointment(start, repeats)
    }

    /// A venue may itself start with a time. “Midnight Cafe” isn't an appointment at midnight.
    private static let timeName = #"(?:\#(clearTime)|\#(part))\s(?:(?:club|hall|caf[eé]|room|market|lounge|bar|house|studio)\b"#
        + #"|(?<=\b(?:\#(part)|\#(noon))\s)(?!(?:\#(weekday)|\#(nearDay)|\#(month)|with|at|by|for|in|on|to|from|next|this|until|till|about|every|each)\b)(?-i:\p{Lu}))"#

    /// “Cafe Zoe 1pm with Anna tomorrow”: take the day at the end, then look for the missing hour.
    /// A second day or hour can belong to the name, as in “Blue Monday Club” or “The 5pm Club”.
    private func endOfPlace(in tail: String, after title: Substring) -> String.Index {
        guard tail.contains(where: \.isWhitespace) || has("^" + Self.weekday + "$", in: tail) else { return tail.endIndex }
        let day = dayPattern
        let date = Self.notAfter + #"(?:\#(Self.dayLead){0,3}|\#(Self.weakLead)|coming\s)\#(day)(?:\#(Self.dash)\#(day))?"#
        // Prefer “Dec 25-27” to “2 Dec” in “Hall 2 Dec 25-27”.
        let room = #"(?<=\#(Self.numbered))\d{1,2}\s\#(Self.month)\s\#(Self.number)\#(Self.to)(?!\#(Self.dash)\d)"#
        let dates = #"(?:\#(Self.dayFirst)|\#(Self.monthFirst)|(?!\#(room)|\d{1,2}\s\#(Self.monthFirst))\#(date)"#
            + #"|(?!24/7)\d{1,2}/\d{1,2}(?=\s\#(Self.pair)))"#
        let pair = Self.pair + #"(?!\s\#(Self.month)\b)"#
        let clock = #"(?:(?=\#(Self.clearTime))\#(Self.clock)|\#(Self.clock)(?=\s(?:in\sthe\s\#(Self.part)|at\snight)))"#
        // “Twice” in “at school twice daily” goes with the repeat, not the school.
        let count = #"(?:(?:once|twice|thrice|(?:\d+|two|three)\stimes)\s)?"#
        let rhythm = #"(?:\#(count)\#(Self.adverb)|\#(Self.taskRhythm)|\#(Self.otherRhythm))(?:\s(?:and|or|&)\s\#(Self.weekday)s?)?"#
        let phrases = ["(?<rhythm>\(rhythm))", "(?<day>\(dates))",
                       "(?<hour>\(pair)|\(clock)|\(Self.anyTime))", "(?<length>\(Self.lengthOfEvent))", Self.delay]
        // Commit to whole phrases so a list of dates can't backtrack through every combination.
        let outsideName = #"(?<!\bthe\s)(?!\#(Self.timeName)|\#(Self.weekday)\s(?:on\s)?\#(Self.weekday)\b)"#
        let pattern = #"(?:(?:^|[,;]?\s)\#(outsideName)(?>\#(phrases.joined(separator: "|")))\#(Self.to))+"#
        let matches = Self.regex(pattern)?.matches(in: tail, range: NSRange(tail.startIndex..., in: tail)) ?? []
        // “Sat” without a time may be a word, and “Monday Club” a name.
        let name = #"^(?:[,;]?\s)?(?:(?!\#(Self.fullWeekday)\b)\#(Self.weekday)\b|\#(Self.weekday)\b(?:(?-i:\s\p{Lu})|\s(?:club|hall|caf[eé])\b))"#
        /// “Tomorrow - 1pm” or “friday, maybe 1pm”: nothing but a small word stands between a day and its hour. Only for a line
        /// that names no other day, so all it can replace is today.
        let whenBefore = #"\b(?:\#(Self.nearDay)|\#(Self.weekday)s?|\#(Self.part))\b|\d\s?\#(Self.month)\b|\b\#(Self.month)\s\d|\d/\d|\#(Self.taskRhythm)|\#(Self.adverb)|\#(Self.otherRhythm)"#
        func dayBefore(_ hour: String.Index, at i: Int) -> String.Index? {
            var before = String(title), said = Found()
            guard takeDays(from: &before) == nil else { return nil }
            findDate(in: &before, &said)
            guard i > 0, said.day == nil, said.part == nil, said.repeats == nil, said.moment == nil, !has(whenBefore, in: String(title)),
                  let range = Range(matches[i - 1].range, in: tail), !has(#"[–—-]|\b(?:to|till|until|through)\b"#, in: String(tail[range])),
                  matches[i - 1].range(withName: "day").location != NSNotFound,
                  !["hour", "rhythm", "length"].contains(where: { matches[i - 1].range(withName: $0).location != NSNotFound }),
                  has(#"^[\s,;:.(–—-]*(?:(?:and|or|about|around|approx|approximately|roughly|maybe|probably|perhaps|possibly|say|preferably|ideally|hopefully|exactly|post|starting|from|i\.e|ie)\b[\s,;:.(–—-]*){0,2}$"#, in: String(tail[range.upperBound..<hour])),
                  !has(name, in: String(tail[range.lowerBound...])) else { return nil }
            return range.lowerBound
        }
        var end = tail.endIndex, hasDay = false, hasHour = false
        for (i, match) in matches.enumerated().reversed() {
            guard let range = Range(match.range, in: tail) else { continue }
            let hour = Range(match.range(withName: "hour"), in: tail)
            let date = match.range(withName: "day").location != NSNotFound
            if match === matches.last, has("^" + Self.end, in: String(tail[range.upperBound...])) {
                var rest = String(tail[range])
                _ = eventTime(in: &rest, repeating: has(Self.taskRhythm, in: String(title)))
                if rest.allSatisfy({ $0.isWhitespace || Self.isMark($0) || ",;".contains($0) }) {
                    (end, hasDay, hasHour) = (range.lowerBound, date, hour != nil)
                    continue
                }
            }
            if !hasHour, let hour, !has(#"^\#(Self.part)$"#, in: String(tail[hour])) {
                return !date && !hasDay ? dayBefore(range.lowerBound, at: i) ?? range.lowerBound : range.lowerBound
            }
            if match.range(withName: "rhythm").location != NSNotFound || match.range(withName: "length").location != NSNotFound {
                return range.lowerBound
            }
            if date && !hasDay, !has(name, in: String(tail[range.lowerBound...])) {
                end = range.lowerBound
                hasDay = true
            }
        }
        return end
    }

    /// The words before the place, the place, and the words behind it.
    private func findPlace(in text: String) -> (before: String, place: String, after: String) {
        let pattern = #"(?<!\b(?:look|looks|looking|looked|good|bad|aim|laugh|stare|glance))\s(?:at\s|@\s?)"#
        let time = #"^(?:\#(Self.clock)|\#(Self.noon)|\#(Self.part)|\#(Self.nearDay)|half|quarter|about|around)\b|^\d+[:.-]\d"#
        // Only the last part of a long paste can hold a place. Never cross the omitted middle.
        let start = text.range(of: Self.pasteMark, options: .backwards)?.upperBound ?? text.startIndex
        let matches = Self.regex(pattern)?.matches(in: text, options: .withTransparentBounds, range: NSRange(start..., in: text)) ?? []
        let nowhere = (text, "", "")
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            let tail = String(text[range.upperBound...])
            if has(time, in: tail), !has("^" + Self.timeName, in: tail) { continue }
            guard !has(#"^(?:least|most|all|once|first|last|risk|ease|random|a\stime)\b"#, in: tail) else { return nowhere }
            let end = endOfPlace(in: tail, after: text[..<range.lowerBound])
            if end == tail.startIndex { continue }
            guard tail[..<end].contains(where: \.isLetter) else { return nowhere }
            return (String(text[..<range.lowerBound]), String(tail[..<end]), String(tail[end...]))
        }
        return nowhere
    }
}
