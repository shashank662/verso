import Foundation

/// What the Mac was doing between two looks at it, and for whom.
public struct MacMoment: Hashable, Sendable {
    public struct Share: Hashable, Sendable, Identifiable {
        public var group: MacGroup
        /// The part of the whole Mac, all cores together.
        public var cpu: Double
        public var memory: Double
        public var processes: [Part] = []
        public var count = 0
        public var id: String { group.id }
    }
    /// One process of a group. Only for right now, not for later.
    public struct Part: Hashable, Sendable { public var process: MacProcess, cpu: Double }

    public var from: Date, to: Date
    public var busy: Double
    public var memoryUsed: Double, memory: Double, swap: Double
    public var pressure: MacReading.Pressure
    /// The most work first.
    public var shares: [Share]

    public init(from: Date, to: Date, busy: Double, memoryUsed: Double = 0, memory: Double = 0, swap: Double = 0, pressure: MacReading.Pressure = .normal, shares: [Share]) {
        (self.from, self.to, self.busy, self.memoryUsed, self.memory, self.swap, self.pressure, self.shares) = (from, to, busy, memoryUsed, memory, swap, pressure, shares)
    }

    /// nil for two looks in the same moment.
    public init?(_ old: MacReading, _ new: MacReading, home: String = NSHomeDirectory()) {
        let room = (new.clock - old.clock) * Double(new.cores)
        guard new.clock - old.clock > 0.2 else { return nil }
        let before = Dictionary(old.processes.map { ($0.id, $0.cpu) }) { a, _ in a }, here = Set(new.processes.map(\.id))
        // What was not there before has done all its work since. A list without macOS in it says nothing about macOS.
        let knewOthers = old.processes.contains { !$0.isMine }
        var work: [MacProcess.ID: Double] = [:], byNumber: [Int32: MacProcess.ID] = [:]
        for process in new.processes {
            byNumber[process.pid] = process.id
            work[process.id] = before[process.id].map { process.cpu - $0 } ?? (process.isMine || knewOthers ? process.cpu : 0)
        }
        // What has finished in between is part of its parent's time now. All but the last bit of it was counted before.
        for gone in old.processes where gone.isMine && !here.contains(gone.id) {
            if let parent = byNumber[gone.parent], before[parent] != nil { work[parent, default: 0] -= gone.cpu }
        }
        let groups = MacGroup.groups(new.processes, home: home)
        var shares: [String: Share] = [:]
        for process in new.processes {
            guard let group = groups[process.id] else { continue }
            let cpu = max(0, work[process.id] ?? 0) / room
            var share = shares[group.id] ?? Share(group: group, cpu: 0, memory: 0)
            share.cpu += cpu
            share.memory += process.memory
            share.count += 1
            share.processes.append(Part(process: process, cpu: cpu))
            shares[group.id] = share
        }
        let busy = min(1, max(0, (new.worked - old.worked) / room)), known = shares.values.reduce(0) { $0 + $1.cpu }
        // Nobody but macOS can say what this was.
        if busy > known { shares[MacGroup.rest.id, default: Share(group: MacGroup.rest, cpu: 0, memory: 0)].cpu += busy - known }
        for id in shares.keys { shares[id]?.processes.sort { ($0.cpu, $0.process.memory) > ($1.cpu, $1.process.memory) } }
        self.init(from: old.date, to: new.date, busy: max(busy, min(1, known)), memoryUsed: new.memoryUsed, memory: new.memory, swap: new.swap, pressure: new.pressure, shares: Self.sorted(Array(shares.values)))
    }

    static func sorted(_ shares: [Share]) -> [Share] { shares.sorted { ($0.cpu, $0.memory, $1.id) > ($1.cpu, $1.memory, $0.id) } }

    /// Small enough to keep for hours: those that mattered, without their single processes.
    var brief: MacMoment {
        var brief = self
        let largest = Set(shares.sorted { $0.memory > $1.memory }.prefix(6).map(\.id))
        brief.shares = shares.enumerated().filter { $0.offset < 6 || largest.contains($0.element.id) }.map { var share = $0.element; share.processes = []; return share }
        return brief
    }

    /// From here on it can be felt.
    public static let much = 0.5

    /// The one that does most of it.
    public var culprit: Share? {
        guard busy >= Self.much, let first = shares.first, first.cpu >= busy / 2 else { return nil }
        return first
    }
}

/// The last hours, in memory only. What somebody has had open is nobody's business tomorrow.
public struct MacHistory: Sendable {
    public static let length = 6 * 3600.0
    public private(set) var moments: [MacMoment] = []
    public init() {}

    public mutating func add(_ moment: MacMoment) {
        moments.append(moment.brief)
        moments.removeAll { $0.to < moment.to.addingTimeInterval(-Self.length) || $0.from > moment.to }
    }

    /// All of a stretch of time in one, each part of it for as long as it took.
    public func summary(from: Date, to: Date) -> MacMoment? {
        let parts = moments.filter { $0.to > from && $0.from < to }
        guard let first = parts.first, let last = parts.last else { return nil }
        let whole = parts.reduce(0) { $0 + max($1.to.timeIntervalSince($1.from), 1) }
        var shares: [String: MacMoment.Share] = [:], busy = 0.0
        for part in parts {
            let weight = max(part.to.timeIntervalSince(part.from), 1) / whole
            busy += part.busy * weight
            for share in part.shares {
                var sum = shares[share.id] ?? MacMoment.Share(group: share.group, cpu: 0, memory: 0)
                sum.cpu += share.cpu * weight
                (sum.memory, sum.count) = (max(sum.memory, share.memory), max(sum.count, share.count))
                shares[share.id] = sum
            }
        }
        return MacMoment(from: max(from, first.from), to: min(to, last.to), busy: busy, memoryUsed: parts.map(\.memoryUsed).max() ?? 0, memory: last.memory, swap: parts.map(\.swap).max() ?? 0,
                         pressure: parts.map(\.pressure).max() ?? .normal, shares: MacMoment.sorted(Array(shares.values)))
    }

    /// How long the same one has kept the Mac busy, up to this moment.
    public func since(_ moment: MacMoment) -> Date? {
        guard let culprit = moment.culprit else { return nil }
        var start = moment.from
        for old in moments.reversed() where old.to <= moment.to {
            // A gap is a Mac that slept.
            guard old.culprit?.id == culprit.id, start.timeIntervalSince(old.to) < 180 else { break }
            start = min(start, old.from)
        }
        return start
    }
}

extension MacMoment {
    /// The answer to "why is it slow?", in a few words.
    public func headline(since: Date? = nil, isPast: Bool = false) -> (title: String, text: String) {
        func gigabytes(_ bytes: Double) -> String { Self.size(bytes) }
        let most = shares.max { $0.memory < $1.memory }
        if pressure == .full { return (isPast ? "Memory was full" : "Memory is full", most.map { "\($0.group.name) \(isPast ? "used" : "uses") the most, \(gigabytes($0.memory))." } ?? "") }
        if let culprit {
            let minutes = since.map { Int(to.timeIntervalSince($0) / 60) } ?? 0
            let time = isPast || minutes < 2 ? "" : minutes < 120 ? ", for \(minutes) minutes now" : ", for \(minutes / 60) hours now"
            return ("Mostly \(culprit.group.name)", "\(isPast ? "It used" : "It uses") \(Self.percent(culprit.cpu)) of the processor\(time).")
        }
        if busy >= Self.much { return (isPast ? "Several things at once" : "Several things at once", shares.prefix(3).map(\.group.name).joined(separator: ", ") + ".") }
        if pressure == .tight { return (isPast ? "Memory was tight" : "Memory is getting tight", most.map { "\($0.group.name) \(isPast ? "used" : "uses") the most, \(gigabytes($0.memory))." } ?? "") }
        return (isPast ? "It had plenty to spare" : "Plenty to spare", isPast ? "Nothing here would have slowed it down." : "Nothing is slowing your Mac down.")
    }

    public static func percent(_ part: Double) -> String { part > 0 && part < 0.01 ? "<1%" : "\(Int((part * 100).rounded()))%" }

    public static func size(_ bytes: Double) -> String {
        let mega = bytes / 1_048_576
        if mega < 1000 { return "\(Int(mega.rounded())) MB" }
        let giga = mega / 1024
        return giga < 10 ? String(format: "%.1f GB", giga) : "\(Int(giga.rounded())) GB"
    }
}
