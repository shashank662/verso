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
        /// How many commands somebody has started, without what those have started themselves.
        public var starts = 0
        public var id: String { group.id }
    }
    /// One process of a group. Only for right now, not for later.
    public struct Part: Hashable, Sendable {
        public var process: MacProcess, cpu: Double
        /// The nearest one in the same group that has started it, also when a shell is in between, which belongs to the terminal.
        public var starter: MacProcess.ID?
    }

    public var from: Date, to: Date
    public var busy: Double
    public var memoryUsed: Double, memory: Double, swap: Double
    public var pressure: MacReading.Pressure
    /// The most work first.
    public var shares: [Share]

    public init(from: Date, to: Date, busy: Double, memoryUsed: Double = 0, memory: Double = 0, swap: Double = 0, pressure: MacReading.Pressure = .normal, shares: [Share]) {
        (self.from, self.to, self.busy, self.memoryUsed, self.memory, self.swap, self.pressure, self.shares) = (from, to, busy, memoryUsed, memory, swap, pressure, shares)
    }

    /// Between one look and the next. nil when they are too close, or the Mac slept in between.
    public init?(_ old: MacReading, _ new: MacReading, home: String = NSHomeDirectory()) {
        let room = (new.clock - old.clock) * Double(new.cores)
        guard new.clock - old.clock > 0.2, !new.isApart(from: old) else { return nil }
        // One without macOS in it can't say what macOS did, so nothing is said about its parts rather than something wrong.
        let knowsOthers = old.knowsOthers && new.knowsOthers
        let processes = new.processes.filter { $0.isMine || knowsOthers }, groups = MacGroup.groups(processes, home: home)
        let work = Work(old, new, processes)
        var shares: [String: Share] = [:]
        func add(_ seconds: Double, to group: MacGroup) { shares[group.id, default: Share(group: group, cpu: 0, memory: 0)].cpu += seconds }
        let byNumber = Dictionary(processes.map { ($0.pid, $0) }) { a, b in a.isMine ? a : b }
        func nearest(above process: MacProcess, in group: MacGroup) -> MacProcess.ID? {
            var last = process, steps = 0
            while steps < 40, let next = byNumber[last.parent], next.pid != last.pid {
                if groups[next.id] == group { return next.id }
                (last, steps) = (next, steps + 1)
            }
            return nil
        }
        for process in processes {
            guard let group = groups[process.id] else { continue }
            let own = work.own[process.id] ?? 0
            guard !process.isOver else { if own > 0 { add(own, to: group) }; continue }
            add(own, to: group)
            shares[group.id]?.memory += process.memory
            shares[group.id]?.count += 1
            let starter = nearest(above: process, in: group)
            shares[group.id]?.processes.append(Part(process: process, cpu: own, starter: starter))
            if case .job = group.kind, starter == nil { shares[group.id]?.starts += 1 }
        }
        work.handOut(old, groups, home: home) { add($0, to: $1) }
        // Two ways of counting are never quite the same, and nothing can have done more than all of it.
        let sum = shares.values.reduce(0) { $0 + $1.cpu }, scale = 1 / max(room, sum)
        shares = shares.mapValues { share in
            var share = share
            share.cpu *= scale
            share.processes = share.processes.map { Part(process: $0.process, cpu: $0.cpu * scale, starter: $0.starter) }.sorted { ($0.cpu, $0.process.memory) > ($1.cpu, $1.process.memory) }
            return share
        }
        let known = sum * scale, busy = min(1, max(known, (new.worked - old.worked) / room))
        // Nobody but macOS can say what this was.
        if busy > known { shares[MacGroup.rest.id, default: Share(group: MacGroup.rest, cpu: 0, memory: 0)].cpu += busy - known }
        self.init(from: old.date, to: new.date, busy: busy, memoryUsed: new.memoryUsed, memory: new.memory, swap: new.swap, pressure: new.pressure, shares: Self.sorted(Array(shares.values)))
    }

    /// Who has done how much between two looks, in seconds of one core.
    ///
    /// What has finished hands all of its time to whoever collects it, often much later. All but the last bit of that was counted while it
    /// was still there, so it is taken off again. What is left was too short to be seen itself.
    private struct Work {
        var own: [MacProcess.ID: Double] = [:]
        /// What has come from finished children and wasn't counted before, and which of them were known.
        private var left: [(heir: MacProcess, seconds: Double, gone: [MacProcess])] = []

        init(_ old: MacReading, _ new: MacReading, _ processes: [MacProcess]) {
            let before = Dictionary(old.processes.map { ($0.id, $0) }) { a, _ in a }, numbers = Dictionary(old.processes.map { ($0.pid, $0) }) { a, b in a.isMine ? a : b }
            let here = Dictionary(processes.map { ($0.id, $0) }) { a, _ in a }
            var gone: [MacProcess.ID: [MacProcess]] = [:]
            for process in old.processes where process.isMine && here[process.id] == nil {
                // Its parent may have finished as well. Then it has gone to the next one up.
                var heir = numbers[process.parent], steps = 0
                while let one = heir, here[one.id] == nil, steps < 40 { heir = one.parent == one.pid ? nil : numbers[one.parent]; steps += 1 }
                if let heir { gone[heir.id, default: []].append(process) }
            }
            for process in processes {
                let last = before[process.id]
                // It came and went since the last look. Nobody knows what it was, only who has started it.
                if process.isOver, last == nil {
                    if let heir = processes.first(where: { $0.pid == process.parent && $0.isMine && !$0.isOver }) { left.append((heir, process.cpu + process.inherited, [])) }
                    continue
                }
                // What was not there before has done all its work since.
                own[process.id] = max(0, process.cpu - (last?.cpu ?? 0))
                let children = gone[process.id] ?? [], known = children.reduce(0) { $0 + $1.cpu + $1.inherited }
                let seconds = process.inherited - (last?.inherited ?? 0) - known
                if seconds > 0.001 { left.append((process, seconds, children)) }
            }
            // It can have been collected long after it finished. No more than the Mac really did can be from now.
            let free = max(0, new.worked - old.worked - own.values.reduce(0, +)), sum = left.reduce(0) { $0 + $1.seconds }
            if sum > free { for i in left.indices { left[i].seconds *= free / sum } }
        }

        func handOut(_ old: MacReading, _ groups: [MacProcess.ID: MacGroup], home: String, add: (Double, MacGroup) -> Void) {
            guard !left.isEmpty else { return }
            let before = left.contains { !$0.gone.isEmpty } ? MacGroup.groups(old.processes, home: home) : [:]
            for (heir, seconds, gone) in left {
                guard let group = groups[heir.id] else { continue }
                var rest = seconds
                // The end of something that was seen at work is its own, but not more than it had done until then, with all it had started: a
                // command that only waited is not to blame for the one after it.
                for process in gone.sorted(by: { $0.cpu + $0.inherited > $1.cpu + $1.inherited }) where !MacGroup.isShell(process) {
                    guard rest > 0, let group = before[process.id] else { continue }
                    let part = min(rest, process.cpu + process.inherited)
                    add(part, group)
                    rest -= part
                }
                guard rest > 0.001 else { continue }
                if case .job = group.kind { add(rest, group) } else { add(rest, MacGroup.isShell(heir) ? MacGroup.passing(of: heir, in: group, home: home) : group) }
            }
        }
    }

    static func sorted(_ shares: [Share]) -> [Share] { shares.sorted { ($0.cpu, $0.memory, $1.id) > ($1.cpu, $1.memory, $0.id) } }

    /// Several in a row as one, each for as long as it took. Memory is the most there was, or what there is now.
    public static func joined(_ parts: [MacMoment], isNow: Bool = false) -> MacMoment? {
        guard let first = parts.first, let last = parts.last else { return nil }
        func length(_ part: MacMoment) -> Double { max(part.to.timeIntervalSince(part.from), 0.1) }
        let whole = parts.reduce(0) { $0 + length($1) }
        var shares: [String: Share] = [:], single: [MacProcess.ID: Double] = [:], busy = 0.0
        for part in parts {
            let weight = length(part) / whole
            busy += part.busy * weight
            for share in part.shares {
                var sum = shares[share.id] ?? Share(group: share.group, cpu: 0, memory: 0)
                sum.cpu += share.cpu * weight
                if !isNow { (sum.memory, sum.count) = (max(sum.memory, share.memory), max(sum.count, share.count)) }
                shares[share.id] = sum
                if isNow { for one in share.processes { single[one.process.id, default: 0] += one.cpu * weight } }
            }
        }
        if isNow {
            for share in last.shares {
                shares[share.id]?.memory = share.memory
                shares[share.id]?.count = share.count
                shares[share.id]?.starts = share.starts
                let processes = share.processes.map { Part(process: $0.process, cpu: single[$0.process.id] ?? 0, starter: $0.starter) }
                shares[share.id]?.processes = processes.sorted { ($0.cpu, $0.process.memory) > ($1.cpu, $1.process.memory) }
            }
            // It is over, and had hardly done anything.
            shares = shares.filter { $0.value.count > 0 || $0.value.cpu >= 0.005 }
        }
        func most(_ value: (MacMoment) -> Double) -> Double { isNow ? value(last) : parts.map(value).max() ?? 0 }
        return MacMoment(from: first.from, to: last.to, busy: busy, memoryUsed: most(\.memoryUsed), memory: last.memory, swap: most(\.swap),
                         pressure: isNow ? last.pressure : parts.map(\.pressure).max() ?? .normal, shares: sorted(Array(shares.values)))
    }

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

    /// All of a stretch of time in one.
    public func summary(from: Date, to: Date) -> MacMoment? {
        guard var whole = MacMoment.joined(moments.filter { $0.to > from && $0.from < to }) else { return nil }
        (whole.from, whole.to) = (max(from, whole.from), min(to, whole.to))
        return whole
    }

    /// How long the same one has kept the Mac busy, up to this moment.
    public func since(_ moment: MacMoment) -> Date? {
        guard let culprit = moment.culprit else { return nil }
        var start = moment.from
        for old in moments.reversed() where old.to <= moment.to {
            // The current minute isn't in here yet. A longer gap is a Mac that slept, or that nobody was at.
            guard old.culprit?.id == culprit.id, start.timeIntervalSince(old.to) < 90 else { break }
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
        if busy >= Self.much { return ("Several things at once", shares.prefix(3).map(\.group.name).joined(separator: ", ") + ".") }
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
