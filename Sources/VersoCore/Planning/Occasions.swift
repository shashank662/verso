import Foundation

// What is worth mentioning from the user's calendars, birthdays and anniversaries above all, and when it may be said.
//
// This only thinks. It gets plain events and gives back plain sentences, so every odd case can be tested, and it makes no
// difference where the events come from.

/// The part of life a calendar belongs to.
public enum Profile: String, Codable, Sendable { case personal, work }

/// Where calendars come from, such as one of the user's Google accounts.
public struct CalendarAccount: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    /// Two accounts are often both called “Google”. Then only the names of their calendars tell them apart.
    public var calendars: [String]
    public init(id: String, title: String, calendars: [String]) { (self.id, self.title, self.calendars) = (id, title, calendars) }

    /// The address that says whose account this is: in its title, or else as the name of a calendar, the way Google does it. nil when
    /// it could be anybody's, like a “Google” with a “Calendar” in it, or one of two people who show each other theirs.
    var owner: String? {
        func addresses(_ text: String) -> Set<String> {
            Set(text.lowercased().matches(of: /[\p{L}\p{N}._%+\-]+@(?:[\p{L}\p{N}\-]+\.)+\p{L}{2,}/).map { String($0.output) }.filter { !$0.hasSuffix("calendar.google.com") })
        }
        let own = addresses(title), named = Set(calendars.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { addresses($0) == [$0] })
        let clear = own.isEmpty ? named : own
        return clear.count == 1 ? clear.first : nil
    }
}

/// An event as it stands in a calendar.
public struct CalendarEvent: Hashable, Sendable {
    /// Stays the same after a restart, and every time the event repeats.
    public var id: String
    public var title: String
    /// For one that takes all day, when that day starts.
    public var start: Date
    /// Exclusive, as in EventKit.
    public var end: Date?
    public var isAllDay: Bool
    public var isYearly: Bool
    /// The id of the account, and the name of the calendar.
    public var account: String, calendar: String
    /// macOS makes a calendar of its own from the dates of birth in Contacts.
    public var isFromBirthdays: Bool

    public init(id: String, title: String, start: Date, end: Date? = nil, isAllDay: Bool = false, isYearly: Bool = false, account: String, calendar: String = "", isFromBirthdays: Bool = false) {
        self.end = end
        (self.id, self.title, self.start, self.isAllDay, self.isYearly) = (id, title, start, isAllDay, isYearly)
        (self.account, self.calendar, self.isFromBirthdays) = (account, calendar, isFromBirthdays)
    }
}

/// What the user has chosen about calendars. Whatever can't be read is as usual, so one odd value never costs the others.
public struct CalendarChoices: Codable, Hashable, Sendable {
    public struct Account: Codable, Hashable, Sendable {
        /// What it was called the last time, and what was in it. That names it once it is gone, and helps to know it again.
        public var title: String
        public var calendars: [String]
        /// nil is off.
        public var profile: Profile?
        /// Not only birthdays and anniversaries.
        public var saysEverything = false
        public init(_ account: CalendarAccount, _ profile: Profile?, saysEverything: Bool = false) { (title, calendars, self.profile, self.saysEverything) = (account.title, account.calendars, profile, saysEverything) }

        /// The address in it, if that is clear.
        public var owner: String? { CalendarAccount(id: "", title: title, calendars: calendars).owner }
        /// The same names alone mean little, since most accounts are called “Google” and have a “Calendar”. It takes an address as well.
        func isSame(as account: CalendarAccount) -> Bool { title == account.title && calendars == account.calendars && owner != nil }
        /// Whether this may have become that one. The user knows, so it is only good for a hint and for tidying up afterwards.
        public func mayBe(_ account: CalendarAccount) -> Bool { title == account.title && (owner == nil || account.owner == nil || owner == account.owner) }
    }
    /// By their ids. Nothing is ever said about an account that isn't in here: it is new, and the user hasn't had a look yet.
    public var accounts: [String: Account] = [:]
    /// 1 is Sunday, as in `Calendar`.
    public var workdays: Set<Int> = [2, 3, 4, 5, 6]
    /// Minutes after midnight. Work that ends earlier than it starts goes on into the next day.
    public var from = 9 * 60 + 30, until = 18 * 60 + 45
    /// From when on personal things are said on a day without work.
    public var free = 10 * 60
    /// How early birthdays are mentioned: 0, 1 or 7 days before, and then again each time that is closer.
    public var ahead = 1
    /// How many minutes before an event.
    public var lead = 10
    public var daysOff: [DayOff] = []
    public var dismissedDays: [DayOff] = []
    public var restsOnDaysOff = true

    public init() {}

    /// macOS gives an account another id when somebody signs in to it again, and sometimes by itself. Where it is certain that it is
    /// still the same one, nobody has to say again whose it is. Any other is new, and nothing is said about it.
    public mutating func recognise(_ found: [CalendarAccount]) {
        for account in found {
            if let known = accounts[account.id] { accounts[account.id] = Account(account, known.profile, saysEverything: known.saysEverything); continue }
            let before = accounts.filter { id, choice in choice.isSame(as: account) && !found.contains { $0.id == id } }
            guard before.count == 1, let (id, choice) = before.first, found.count(where: choice.isSame) == 1 else { continue }
            (accounts[id], accounts[account.id]) = (nil, choice)
        }
    }

    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ usual: T, _ isFine: (T) -> Bool = { _ in true }) -> T { (try? saved.decode(T.self, forKey: key)).flatMap { isFine($0) ? $0 : nil } ?? usual }
        func isTime(_ minutes: Int) -> Bool { (0..<24 * 60).contains(minutes) }
        func days(_ key: CodingKeys) -> [DayOff] {
            guard var list = try? saved.nestedUnkeyedContainer(forKey: key), let count = list.count, count <= DayOff.limit else { return [] }
            var known = Set<DayOff>()
            return (0..<count).compactMap { _ in
                guard let item = try? list.superDecoder(), let day = try? DayOff(from: item), known.insert(day).inserted else { return nil }
                return day
            }
        }
        daysOff = days(.daysOff)
        dismissedDays = days(.dismissedDays).filter { $0.source == .calendar }
        restsOnDaysOff = read(.restsOnDaysOff, true)
        accounts = read(.accounts, accounts)
        workdays = read(.workdays, workdays) { $0.isSubset(of: 1...7) }
        (from, until, free) = (read(.from, from, isTime), read(.until, until, isTime), read(.free, free, isTime))
        ahead = read(.ahead, ahead) { [0, 1, 7].contains($0) }
        lead = read(.lead, lead) { (0...120).contains($0) }
    }

    /// Without a day for it, or when it ends the moment it starts, there is no work.
    public var hasWork: Bool { from != until && !workdays.isEmpty }
}

extension Due {
    func at(_ minutes: Int, _ calendar: Calendar) -> Date { Due(year: year, month: month, day: day, minutes: minutes).date(calendar: calendar) }
}

// MARK: What an event is about

/// An event, once it is clear what it is about.
public struct Occasion: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case birthday, anniversary, workAnniversary, remembrance, event
        public var isHappy: Bool { self != .remembrance && self != .event }
    }
    public var kind: Kind
    /// “Priya’s birthday”, or else the title as it was written.
    public var words: String
    /// Whether the words are Verso's own, so that they go on with “is today”.
    public var isPhrase: Bool
    /// Whose day it is, in small letters, to know the same one again in another calendar.
    public var who: String
    public var day: Due
    /// nil when it takes all day.
    public var start: Date?
    public var id: String, account: String
    /// It is on 29 February, and this year has none.
    var isStandIn = false

    /// Said even if the user only wants to hear about birthdays and anniversaries.
    public var isSpecial: Bool { kind != .event }

    /// `saysAge` is false when the age in the title belongs to another year.
    public init(_ event: CalendarEvent, calendar: Calendar, saysAge: Bool = true) {
        let found = Wording.read(event, saysAge: saysAge)
        (kind, words, isPhrase, who) = (found.kind, found.words, found.isPhrase, found.who)
        day = Due(event.start, hasTime: false, calendar: calendar)
        start = event.isAllDay ? nil : event.start
        (id, account) = (event.id, event.account)
    }

    // MARK: 29 February

    /// The 28th that stands in for a missing 29 February, if that is in the coming week.
    private static func standIn(from today: Due, _ calendar: Calendar) -> Due? {
        (0...7).map { today.adding(days: $0, calendar: calendar) }.first { $0.month == 2 && $0.day == 28 && $0.adding(days: 1, calendar: calendar).month == 3 }
    }

    /// Where to look for events: today and the week after it, with one more day for when the next one has started already.
    ///
    /// Something that repeats every 29 February isn't in a calendar at all in most years, and nobody should be forgotten three
    /// years out of four. So when that day is missing, it is looked for in the next year that has one.
    public static func windows(from now: Date, calendar: Calendar) -> [DateInterval] {
        let today = Due(now, hasTime: false, calendar: calendar)
        func days(_ count: Int, from day: Due) -> DateInterval {
            let start = day.startOfDay(calendar: calendar)
            return DateInterval(start: start, end: max(start, day.adding(days: count, calendar: calendar).startOfDay(calendar: calendar)))
        }
        let leap = standIn(from: today, calendar).flatMap { day in (1...8).map { Due(year: day.year + $0, month: 2, day: 29) }.first { Due(text: $0.text) != nil } }
        return [days(9, from: today)] + (leap.map { [days(1, from: $0)] } ?? [])
    }

    /// Everything found in those windows.
    public static func all(in events: [CalendarEvent], now: Date, calendar: Calendar) -> [Occasion] {
        let today = Due(now, hasTime: false, calendar: calendar)
        func isNear(_ event: CalendarEvent) -> Bool { Due(event.start, hasTime: false, calendar: calendar).daysAway(from: now, calendar: calendar) <= 9 }
        let near = events.filter(isNear).map { Occasion($0, calendar: calendar) }
        guard let standIn = standIn(from: today, calendar) else { return near }
        return near + events.filter { !isNear($0) && ($0.isYearly || $0.isFromBirthdays) }.compactMap { event in
            var occasion = Occasion(event, calendar: calendar, saysAge: false)
            guard occasion.isSpecial, (occasion.day.month, occasion.day.day) == (2, 29) else { return nil }
            (occasion.day, occasion.start, occasion.isStandIn) = (standIn, nil, true)
            return occasion
        }
    }
}

/// Makes out whose birthday or anniversary it is, from the way people write such things down: “Priya's 30th birthday”,
/// “Happy bday Priya!”, “Birthday - Priya”, “Mummy Papa ki anniversary”.
///
/// When in doubt the title is said the way it was written, which is never wrong, or it is an event like any other.
enum Wording {
    private enum Role {
        case birthday, anniversary, remembrance, several
        case work, wedding, years
        case happy, filler, of, belongs, and, mine
        /// About something around that day, and not the day itself: a party, a present, a sale.
        case aside
        /// Not to be put into other words.
        case asWritten
    }

    private static let roles: [String: Role] = {
        let words: [(Role, String)] = [
            (.birthday, "birthday bday b'day b-day b.day hbd janamdin janmdin janmadin janamdiwas janmdiwas janamdivas janmdivas 🎂 जन्मदिन जनमदिन जन्मदिवस"),
            (.anniversary, "anniversary aniversary anniversery anniversry anniv workiversary saalgirah salgirah saalgira salgira varshgaanth varshganth सालगिरह वर्षगांठ वर्षगाँठ"),
            (.remembrance, "punyatithi barsi पुण्यतिथि बरसी"),
            (.several, "birthdays bdays anniversaries"),
            (.work, "work service job"), (.wedding, "wedding marriage shaadi shadi vivah शादी विवाह"), (.years, "year years yr yrs saal"),
            (.happy, "happy belated advance advanced mubarak"), (.of, "of"), (.belongs, "ka ki ke का की के"), (.and, "and & + / , n aur और"),
            (.mine, "my our me mera meri mere hamara hamari humara humari मेरा मेरी हमारी"),
            (.filler, "a an it's its is has today tomorrow tonight wish wishes wishing call text message ping remember remind reminder don't dont forget dear to for on you her his their ho hai"),
            (.aside, "party parties celebration celebrations celebrate celebrating bash dinner lunch brunch breakfast drinks treat cake cakes gift gifts present presents card cards flowers bouquet decoration decorations balloons shopping "
                + "buy purchase plan plans planning prep preparation preparations organise organize meeting meetup sync review retro demo launch release rollout sale sales offer offers discount discounts deal deals coupon coupons "
                + "edition campaign event events leave holiday vacation trip travel flight tickets reservation booking idea ideas budget poll survey surprise invite invites invitation invitations rsvp venue restaurant photoshoot "
                + "video webinar podcast puja pooja havan with collection contribution पार्टी"),
            (.asWritten, "death demise remembrance memorial memory passing late birth engagement roka company founding foundation first second third golden silver diamond half eve week weekend month"),
        ]
        return Dictionary(words.flatMap { role, text in text.split(separator: " ").map { (String($0), role) } }, uniquingKeysWith: { first, _ in first })
    }()

    /// “anniv.” is looked up without its dot. “A.” and “A” are somebody's initial.
    private static func role(_ word: String) -> Role? {
        let key = word.lowercased()
        return word == "A" ? nil : roles[key] ?? (key.hasSuffix(".") && key.count > 3 ? roles[String(key.dropLast())] : nil)
    }

    typealias Reading = (kind: Occasion.Kind, words: String, isPhrase: Bool, who: String)

    /// What a calendar is about, going by its name: “Birthdays”, but not “Birthday party ideas”.
    private static func topics(of calendar: String) -> Set<Occasion.Kind> {
        let words = parts(of: calendar).joined()
        guard !words.contains(where: { role($0) == .aside }) else { return [] }
        return Set(words.compactMap { word in
            switch role(word) { case .birthday: .birthday; case .anniversary: .anniversary; case .several: several(word); default: nil }
        })
    }

    private static func several(_ word: String) -> Occasion.Kind { word.lowercased().hasPrefix("a") ? .anniversary : .birthday }

    static func read(_ event: CalendarEvent, saysAge: Bool) -> Reading {
        let title = WatchJudge.clip(event.title.split(whereSeparator: \.isWhitespace).joined(separator: " "), to: 90)
        func asWritten(_ kind: Occasion.Kind) -> Reading {
            let who = People.words(title).joined(separator: " ")
            return (kind, title.isEmpty ? "Something without a title" : title, false, who.isEmpty ? title : who)
        }

        let topics = topics(of: event.calendar)
        // “King’s Birthday” is a day off, and nobody the user knows.
        if topics.isEmpty, event.calendar.range(of: "holiday", options: .caseInsensitive) != nil { return asWritten(.event) }
        let repeats = event.isYearly || event.isFromBirthdays || !topics.isEmpty, isDay = repeats || event.isAllDay
        // “PRIYA'S BIRTHDAY” is only loud. Taken from the title as it is, because a line break is a break as well.
        let start = String(event.title.prefix(200)), parts = parts(of: start == start.uppercased() ? start.lowercased() : start)

        guard let found = find(in: parts) else {
            // In macOS's own calendar the title always says what it is, only this time not in a language known here.
            if event.isFromBirthdays { return asWritten(.birthday) }
            // In a calendar called “Birthdays” an event may only be called “Priya”.
            guard let topic = topics.first else { return asWritten(.event) }
            guard topics.count == 1, let first = parts.first, let name = name(first) else { return asWritten(topics.count == 1 ? topic : .anniversary) }
            return phrase(topic, name, nil)
        }

        // Back from the word itself: “Priya's | happy 30th wedding | anniversary”
        let words = parts[found.part], itself = words[found.words.lowerBound].lowercased()
        var kind = found.kind, end = found.words.lowerBound, number = found.number, isHappy = false, belongs = false
        if itself == "workiversary" { kind = .workAnniversary }
        while end > 0 {
            let role = role(words[end - 1])
            if role == .work, kind == .anniversary { kind = .workAnniversary }
            else if role == .happy { isHappy = true }
            else if role == .belongs { belongs = true }
            else if let count = count(words[end - 1]) { number = number ?? count }
            else if role != .years, role != .wedding || kind != .anniversary { break }
            end -= 1
        }
        func isLoose(_ word: String) -> Bool { [.filler, .and, .of, .happy].contains(role(word)) }
        // Every other cake is decoration.
        func trimmed(_ words: ArraySlice<String>) -> [String] {
            var words = words.filter { $0 != "🎂" }.drop(while: isLoose)
            while let last = words.last, isLoose(last) || count(last) != nil { words.removeLast() }
            return Array(words)
        }
        let before = trimmed(words[..<end]), rest = words[found.words.upperBound...], after = trimmed(rest)
        belongs = belongs || before.last.map { own($0) != nil } == true

        let all = words[..<found.words.lowerBound] + rest
        // Around the day, or not. What comes back every year is the day itself, or at least meant as a reminder of it.
        let isAside = all.contains { role($0) == .aside } || (!isDay && parts.joined().contains { role($0) == .aside })
        if isAside { return repeats ? asWritten(kind) : asWritten(.event) }

        // These are followed by whom they are for.
        let isTold = isHappy || ["hbd", "🎂"].contains(itself) || role(rest.first ?? "") == .of || rest.contains { role($0) == .happy }
        var whose = before.isEmpty ? nil : name(before)
        // At a time and only once it could be anything, so only the plainest wording counts.
        let isPlain = whose != nil ? after.isEmpty && (belongs || isHappy || before.count { role($0) != .and } < 3) : isTold && name(after) != nil
        guard isDay || isPlain else { return asWritten(.event) }

        // Somebody is missed on this day.
        if kind == .remembrance || all.contains(where: { ["death", "demise", "late", "passing"].contains($0.lowercased()) }) { return asWritten(.remembrance) }
        // “Priya's half birthday”: the word in between may matter.
        let isOdd = !belongs && before.dropLast().indices.contains { own(before[$0]) != nil && role(before[$0 + 1]) != .and }
        let isHindi = itself.unicodeScalars.contains { (0x900...0x97F).contains($0.value) }
        let isDouble = all.contains { [.birthday, .anniversary, .remembrance, .several].contains(role($0)) && $0 != "🎂" }
        if found.isSeveral || isOdd || isHindi || isDouble || all.contains(where: { role($0) == .asWritten }) { return asWritten(kind) }

        if whose == nil, before.isEmpty {
            // “Birthday Priya” is clear, but “Birthday Feature Freeze” would be too.
            if !after.isEmpty { whose = isTold || repeats ? after.contains(",") ? nil : name(after) : nil }
            else { whose = parts.indices.lazy.filter { $0 != found.part }.compactMap { name(trimmed(parts[$0][...])) }.first ?? (isHappy ? "your" : nil) }
        }
        guard let whose else { return asWritten(kind) }
        // “Turns 30” is only right once, however often it repeats. In macOS's own calendar it is worked out every year.
        return phrase(kind, whose, saysAge && (!event.isYearly || event.isFromBirthdays) ? number : nil)
    }

    /// The first word that says what it is about.
    private static func find(in parts: [[String]]) -> (kind: Occasion.Kind, part: Int, words: Range<Int>, number: Int?, isSeveral: Bool)? {
        // The picture of a cake only counts when there are no words for it.
        for isWord in [true, false] {
            for (part, words) in parts.enumerated() {
                for i in words.indices where (words[i] != "🎂") == isWord {
                    let next = i + 1 < words.count ? words[i + 1] : ""
                    // “birth day” and “janam din” are two words for some.
                    for (word, count) in [(words[i], 1), (words[i] + next, 2)] where count == 1 || !next.isEmpty {
                        switch role(word) {
                        case .birthday: return (.birthday, part, i..<i + count, nil, false)
                        case .anniversary: return (.anniversary, part, i..<i + count, nil, false)
                        case .remembrance: return (.remembrance, part, i..<i + count, nil, false)
                        case .several: return (several(word), part, i..<i + count, nil, true)
                        default: break
                        }
                    }
                    if i > 0, ["turns", "turning"].contains(words[i].lowercased()), let age = Int(next), (1...130).contains(age) { return (.birthday, part, i..<i + 2, age, false) }
                }
            }
        }
        return nil
    }

    // MARK: Words

    /// A title in parts, cut where it has a break: “Birthday - Priya (Design)” has three.
    private static func parts(of title: String) -> [[String]] {
        var parts: [[String]] = [[]], word = ""
        let letters = Array(title)
        func endWord() {
            defer { word = "" }
            if word == "'s", let last = parts[parts.count - 1].popLast() { parts[parts.count - 1].append(last + word); return }
            while let first = word.first, "'.-".contains(first) { word.removeFirst() }
            // “Chris'” needs its apostrophe, and “Dr.” its dot.
            while let last = word.last, last == "-" || (last == "." && word.count > 4) || (last == "'" && !word.lowercased().hasSuffix("s'")) { word.removeLast() }
            if !word.isEmpty { parts[parts.count - 1].append(word) }
        }
        func endPart() { endWord(); if !parts[parts.count - 1].isEmpty { parts.append([]) } }
        for (i, letter) in letters.enumerated() {
            if letter.isLetter || letter.isNumber || letter == "." { word.append(letter) }
            else if "'’‘ʼ`´′".contains(letter) { word.append("'") }
            else if "-–—‑".contains(letter) { if word.isEmpty || i + 1 == letters.count || letters[i + 1].isWhitespace { endPart() } else { word.append("-") } }
            else if "&+/,🎂".contains(letter) { endWord(); parts[parts.count - 1].append(String(letter)) }
            else if letter.isNewline || ":;|()[]{}!?•·\"“”".contains(letter) { endPart() }
            else { endWord() }
        }
        endPart()
        return parts.filter { !$0.isEmpty }
    }

    /// “Priya” for “Priya's”, and nil when nothing belongs to that word.
    private static func own(_ word: String) -> String? {
        word.lowercased().hasSuffix("'s") ? String(word.dropLast(2)) : word.lowercased().hasSuffix("s'") ? String(word.dropLast()) : nil
    }

    /// 30 for “30th”, “30” and “30-year”.
    private static func count(_ word: String) -> Int? {
        let digits = word.prefix { ("0"..."9").contains($0) }
        guard ["", "st", "nd", "rd", "th", "-year", "year", "yr", "-yr"].contains(word.dropFirst(digits.count).lowercased()) else { return nil }
        return Int(digits)
    }

    /// The words as a name, or nil if they aren't one.
    private static func name(_ words: [String]) -> String? {
        var words = words, isMine = false
        if let first = words.first, role(first) == .mine { isMine = true; words.removeFirst() }
        if words.isEmpty { return isMine ? "your" : nil }
        let names = words.filter { role($0) != .and }
        guard (1...6).contains(names.count), names.joined().count(where: \.isLetter) > 1, let last = words.last else { return nil }
        guard names.allSatisfy({ word in word.contains(where: \.isLetter) && !word.contains(where: \.isNumber) && ![.aside, .asWritten, .birthday, .anniversary, .remembrance, .several].contains(role(word)) }) else { return nil }
        words[words.count - 1] = own(last) ?? (last.count > 2 && last.hasSuffix(".") ? String(last.dropLast()) : last)
        // “Anna's and Ben's”
        for i in words.indices.dropLast() where role(words[i + 1]) == .and { words[i] = own(words[i]) ?? words[i] }

        let isSmall = names.joined() == names.joined().lowercased()
        var name = isMine ? "your" : ""
        for word in words {
            if word == "," { name += ","; continue }
            name += name.isEmpty ? "" : " "
            if role(word) == .and { name += "and" }
            else if isMine, isSmall { name += word }
            else if isSmall { name += word.capitalized(with: nil) }
            else { name += word }
        }
        return name.contains(where: \.isLetter) ? WatchJudge.clip(name, to: 60) : nil
    }

    private static func phrase(_ kind: Occasion.Kind, _ name: String, _ number: Int?) -> Reading {
        let noun = kind == .birthday ? "birthday" : kind == .workAnniversary ? "work anniversary" : "anniversary"
        let whose = name == "your" ? name : name + (name.lowercased().hasSuffix("s") ? "’" : "’s")
        let ordinal = number.flatMap { (1...130).contains($0) ? "\($0)\(ending($0)) " : nil } ?? ""
        return (kind, "\(whose.replacing("'", with: "’")) \(ordinal)\(noun)", true, People.words(name).joined(separator: " "))
    }

    private static func ending(_ number: Int) -> String {
        if (11...13).contains(number % 100) { return "th" }
        return switch number % 10 { case 1: "st"; case 2: "nd"; case 3: "rd"; default: "th" }
    }
}

// MARK: What to say, and when

/// One thing to say: that somebody's birthday is today or tomorrow, or that something is about to start.
public struct Mention: Hashable, Sendable {
    public var kind: Occasion.Kind
    public var words: String
    public var isPhrase: Bool
    var who: String
    public var day: Due
    /// How many days before it.
    public var ahead: Int
    /// Set for something that starts at a time.
    public var start: Date?
    /// Who says it. When the same birthday is in a calendar for work and in one of the user's own, there are two of these, each in the
    /// words of its own calendars. What somebody has written down about a friend is not for the screen at work.
    public var profile: Profile
    /// What it is remembered by. Several, because an event can get a new id or another title, and be in more than one calendar. Both
    /// profiles have the same, so whoever has closed it at work isn't told again in the evening.
    public var keys: Set<String>
    /// Before and after this there is nothing to say about it.
    public var from: Date, until: Date

    init(_ occasion: Occasion, ahead: Int, start: Date?, profile: Profile, from: Date, until: Date) {
        (kind, words, isPhrase, who, day) = (occasion.kind, occasion.words, occasion.isPhrase, occasion.who, occasion.day)
        (self.ahead, self.start, self.profile, self.from, self.until) = (ahead, start, profile, from, until)
        // An event that is moved is something new to say.
        let time = start.map { String(Int($0.timeIntervalSince1970)) } ?? "\(occasion.day.text) \(ahead)"
        let names = [occasion.id.isEmpty ? nil : "id " + occasion.id, (occasion.isPhrase ? occasion.kind.rawValue : "as written") + " " + occasion.who]
        keys = Set(names.compactMap { $0 }.map { WatchJudge.fingerprint("\($0)\u{0}\(time)") })
    }

    public func isSame(as other: Mention) -> Bool { !keys.isDisjoint(with: other.keys) }

    /// “Priya Sharma” says more than “Priya”, on the same day. “Your wife” is not a longer word for you, though.
    fileprivate func isFuller(than other: Mention) -> Bool {
        let mine = who.split(separator: " "), others = other.who.split(separator: " ")
        return isPhrase && other.isPhrase && (kind, day, ahead) == (other.kind, other.day, other.ahead) && !others.isEmpty && other.who != "your" && mine.count > others.count && mine.starts(with: others)
    }

    /// How much it says, to compare it with others about the same.
    fileprivate var fullness: (Int, Int, String) { (who.count, words.count, words) }

    // MARK: In dialogs

    /// What each dialog says from now on, and what has to be said on top of that. Together that is exactly what is due, and each of it
    /// once. So a dialog goes when it is over, deleted, or not for the profile that is on now, and with its time it comes again.
    public static func share(_ due: [Mention], among shown: [[Mention]]) -> (kept: [[Mention]], new: [Mention]) {
        var left = due
        let kept = shown.map { said in
            let still = Array(left.filter { mention in said.contains { $0.isSame(as: mention) } }.prefix(most))
            left.removeAll(where: still.contains)
            return still
        }
        return (kept, left)
    }

    // MARK: In words

    private var when: String { ahead == 0 ? "Today" : ahead == 1 ? "Tomorrow" : "In a week" }

    /// “Priya’s birthday is today”, “Tomorrow: Anna and Ben’s anniversary”, “Today: Release day”.
    var sentence: String {
        if start != nil { return words }
        guard ahead == 0, isPhrase else { return "\(when): \(words)" }
        return kind == .birthday && who == "your" ? "Happy birthday!" : words.prefix(1).uppercased() + words.dropFirst() + " is today"
    }

    /// As many lines as a dialog has.
    static let most = 3

    /// What goes into one note. What is about to start is soon over, so it doesn't share one with a birthday.
    public static func bundles(_ mentions: [Mention]) -> [[Mention]] {
        [mentions.filter { $0.start == nil }, mentions.filter { $0.start != nil }].flatMap { all in
            stride(from: 0, to: all.count, by: most).map { Array(all[$0..<min($0 + most, all.count)]) }
        }
    }

    /// One is said in a sentence. Several get a line each.
    public static func text(for mentions: [Mention], calendar: Calendar, locale: Locale = .current) -> (title: String, text: String, lines: [Detail]) {
        func clock(_ start: Date) -> String { Due.clock(start, calendar: calendar, locale: locale) }
        guard mentions.count != 1 else {
            let mention = mentions[0]
            if let start = mention.start { return (mention.sentence, "Starts at \(clock(start))", []) }
            let date = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).day().month(.wide)
            return (mention.sentence, mention.ahead > 1 ? mention.day.at(12 * 60, calendar).formatted(date) : "", [])
        }
        let kinds = Set(mentions.map(\.kind)), title = kinds == [.birthday] ? "\(mentions.count) birthdays" : kinds == [.anniversary] ? "\(mentions.count) anniversaries" : mentions.allSatisfy { $0.start != nil } ? "Coming up" : "\(mentions.count) things to remember"
        return (title, "", mentions.map { mention in Detail(mention.start.map(clock) ?? mention.when, mention.words.prefix(1).uppercased() + mention.words.dropFirst()) })
    }
}

/// Everything there is to say on one day, and who may say it at which time.
public struct Agenda: Sendable {
    public let mentions: [Mention]
    private let work: [Range<Date>]
    /// From when on personal things are said, apart from those with a time of their own.
    private let opening: Date
    private let tomorrow: Date
    private let chosen: Profile?

    /// Something that started this long ago is no news any more.
    static let late = 5 * 60.0

    /// `chosen` is the profile that was picked by hand. nil goes by the clock.
    public init(_ occasions: [Occasion], _ choices: CalendarChoices, chosen: Profile? = nil, now: Date, calendar: Calendar) {
        let today = Due(now, hasTime: false, calendar: calendar), midnight = today.startOfDay(calendar: calendar), tomorrow = today.adding(days: 1, calendar: calendar).startOfDay(calendar: calendar)
        let shift = choices.hours(on: today, calendar), free = today.at(choices.free, calendar)
        work = [choices.hours(on: today.adding(days: -1, calendar: calendar), calendar), shift].compactMap { $0 }
        // On a working day, once work is over. If that is only tomorrow, as with a night shift, like on any other day, or else before it.
        opening = shift.map { $0.upperBound < tomorrow ? $0.upperBound : $0.lowerBound > free ? free : midnight } ?? free
        (self.tomorrow, self.chosen) = (tomorrow, chosen)

        let days = [0, 1, 7].filter { $0 <= choices.ahead }
        let all = occasions.compactMap { occasion -> Mention? in
            guard let account = choices.accounts[occasion.account], let profile = account.profile, occasion.isSpecial || account.saysEverything else { return nil }
            if let start = occasion.start, !occasion.isSpecial {
                let mention = Mention(occasion, ahead: 0, start: start, profile: profile, from: start - Double(choices.lead) * 60, until: start + Self.late)
                return mention.from < tomorrow && mention.until > midnight ? mention : nil
            }
            let away = occasion.day.daysAway(from: now, calendar: calendar)
            guard occasion.isSpecial ? days.contains(away) : away == 0 else { return nil }
            // Some calendars have a day of their own for those born on 29 February. It only counts for the profile it belongs to.
            if occasion.isStandIn, occasions.contains(where: { other in
                !other.isStandIn && choices.accounts[other.account]?.profile == profile && [occasion.day, occasion.day.adding(days: 1, calendar: calendar)].contains(other.day)
                    && (other.id == occasion.id || (other.kind, other.who) == (occasion.kind, occasion.who))
            }) { return nil }
            return Mention(occasion, ahead: away, start: nil, profile: profile, from: midnight, until: tomorrow)
        }

        // The same thing, from all the calendars it is in. The fullest first, so that a shorter one finds it.
        var things: [[Mention]] = []
        for mention in all.sorted(by: { $0.fullness > $1.fullness }) {
            let same = things.indices.filter { things[$0].contains { $0.isSame(as: mention) } }, fuller = things.indices.filter { things[$0].contains { $0.isFuller(than: mention) } }
            // “Priya” is “Priya Sharma”, unless there is another Priya on that day. Then nobody can say who is meant.
            if let first = same.first ?? (fuller.count == 1 ? fuller[0] : nil) {
                things[first].append(mention)
                for other in same.dropFirst().reversed() { let more = things.remove(at: other); things[first] += more }
            } else if !fuller.contains(where: { things[$0].contains { $0.profile == mention.profile } }) { things.append([mention]) }
        }
        let kept: [Mention] = things.flatMap { (thing: [Mention]) -> [Mention] in
            let keys = thing.reduce(into: Set()) { $0.formUnion($1.keys) }
            return [Profile.personal, .work].compactMap { (profile: Profile) -> Mention? in
                var own = thing.filter { $0.profile == profile }.max { $0.fullness < $1.fullness }
                own?.keys = keys
                return own
            }
        }
        mentions = kept.sorted { ($0.ahead, $0.start ?? .distantPast, $0.words) < ($1.ahead, $1.start ?? .distantPast, $1.words) }
    }

    public func isWork(at now: Date) -> Bool { chosen.map { $0 == .work } ?? work.contains { $0.contains(now) } }

    private func isOpen(_ mention: Mention, at now: Date) -> Bool {
        guard mention.profile == (isWork(at: now) ? .work : .personal) else { return false }
        return chosen != nil || mention.profile == .work || mention.start != nil || now >= opening
    }

    /// What may be said now.
    public func due(at now: Date) -> [Mention] { mentions.filter { $0.from <= now && now < $0.until && isOpen($0, at: now) } }

    /// The next moment at which that is different, or midnight, when another day has its own.
    public func next(after now: Date) -> Date {
        let current = due(at: now), moments = mentions.flatMap { [$0.from, $0.until] } + work.flatMap { [$0.lowerBound, $0.upperBound] } + [opening]
        return moments.filter { $0 > now && $0 < tomorrow }.sorted().first { due(at: $0) != current } ?? tomorrow
    }
}
