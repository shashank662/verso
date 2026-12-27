import Foundation
import Testing
@testable import VersoCore

/// The same "random" numbers on every run, so a failure can be repeated.
struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func pick<T>(_ options: [T]) -> T { options[Int.random(in: 0..<options.count, using: &self)] }
    mutating func number(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
    /// True about once in `n` times.
    mutating func oneIn(_ n: Int) -> Bool { number(1...n) == 1 }
}

/// The user's own setup, unless something else is asked for.
func calendar(_ zone: String = "Asia/Kolkata", _ locale: String = "en_IN") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.locale = Locale(identifier: locale)
    return calendar
}

/// "2026-12-23 10:00" on the clocks of `calendar`.
func moment(_ text: String, _ calendar: Calendar = calendar()) -> Date {
    let n = text.split { !$0.isNumber }.map { Int($0)! }
    return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4], second: n.count > 5 ? n[5] : 0))!
}

/// "2026-12-23 10:00:00", to compare moments by what the clock on the wall says.
func wall(_ date: Date, _ calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    return String(format: "%04d-%02d-%02d %02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
}

func due(_ text: String) -> Due { Due(text: text)! }

/// Text that tends to break things.
enum Nasty {
    static let bits = [
        "👨‍👩‍👧‍👦", "🇮🇳", "❤️", "🎂", "👍🏽", "مرحبا بالعالم", "שלום", "\u{202E}abc\u{202C}", "\u{200F}", "e\u{301}", "\u{301}", "a\u{301}\u{323}\u{302}", "हिंदी", "क्षत्रिय", "日本語", "\u{200D}", "\u{200B}", "\u{FEFF}",
        "\u{0}", "\u{1}", "\u{2}", "\u{3}", "\u{7}", "\u{1B}[31m", "\u{7F}", "\u{85}", "\u{2028}", "\r\n", "\n", "\t", "\u{A0}", "\u{3000}", "   ",
        "(", ")", "[", "]", "{", "}", "*", "+", "?", ".", "^", "$", "|", "\\", "\\d+", "(?:", "$1", "%@", "%s", "%n", "'", "\"", "“", "”", "’", "`", "<", ">", "&", "&amp;", "</script", "<!--", "#", "##", "@", "!",
        "!!!", "/", ":", ";", ",",
        "-", "–", "—", "_", "=", "~", "0", "00", "1", "31", "99", "12:60", "25:00", "24:00", "-1", "1e999", "99999999999999999999", "٣", "५", "２", "½", "²", "ſ", "K", "İ", "ß", "Ǆ", "\u{600}", "\u{E01EF}",
    ]
    /// Words the parser knows, so that random text gets deep into it.
    static let words = [
        "remind me", "to", "call mom", "tomorrow", "today", "tonight", "day after tomorrow", "the", "next", "last", "every", "each", "on", "by", "before", "at", "in", "from", "until", "for", "this", "coming", "due",
        "due:",
        "friday", "fri", "sat", "sun", "mondays", "weekend", "weekday", "weekdays", "week", "month", "year", "day", "daily", "monthly", "morning", "afternoon", "evening", "night", "noon", "midnight", "am", "pm",
        "a.m.", "o'clock",
        "5", "12", "17:30", "9.30", "5pm", "11am", "3-4pm", "10:00-11:00", "31", "31st", "1st", "2nd", "25 dec", "dec 25", "29 feb", "31/2", "3/4", "3/4/27", "12/25", "2027-01-31", "1-2-2027", "2 may", "minutes",
        "20 minutes", "2 hours", "an hour", "half an hour", "and a half",
        "3 days", "a couple of", "two", "from now", "later", "#work", "#home", "#a", "#", "!high", "!urgent", "!!", "bug:", "task:", "story:", "iPhone", "https://x.com/2026/12/25", "monday.com", "24/7", "1/2 kg",
    ]

    static func text(_ random: inout Seeded, pieces: ClosedRange<Int> = 0...12) -> String {
        (0..<random.number(pieces)).map { _ in
            let piece = random.oneIn(3) ? random.pick(bits) : random.pick(words)
            return piece + (random.oneIn(4) ? "" : " ")
        }.joined()
    }
}

/// How many times longer than on somebody's own Mac things may take. GitHub's are slow, and the workflow says so with VERSO_SLOW.
let slowness = ProcessInfo.processInfo.environment["VERSO_SLOW"].flatMap(Double.init) ?? 1

/// Fails when something takes seconds. That is long enough for a busy machine running every test at once, and far too short for
/// anything that grows with the square of its input.
func expectQuick(_ comment: Comment = "", sourceLocation: SourceLocation = #_sourceLocation, _ work: () -> Void) {
    #if DEBUG
    let limit = Duration.seconds(10 * slowness)
    #else
    let limit = Duration.seconds(3 * slowness)
    #endif
    let time = ContinuousClock().measure(work)
    if ProcessInfo.processInfo.environment["SHOW_TIMES"] != nil { print("quick", time, sourceLocation.fileName, sourceLocation.line) }
    #expect(time < limit, comment, sourceLocation: sourceLocation)
}
