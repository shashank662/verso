import Darwin
import Foundation

/// Ending what is in the way, and only that.
extension MacMoment.Share {
    public enum Way: Hashable, Sendable {
        /// An app closes by itself, and asks about unsaved work first.
        case ask
        /// A command is told to stop.
        case stop
        /// Whatever is still there after that.
        case force
    }

    /// Not macOS, which would only start it again or take the session along, not what a terminal holds, and not this app, however it is called.
    public func canEnd(me: Int32 = getpid()) -> Bool {
        switch group.kind {
        case .system, .terminal: return false
        case .app, .job: return processes.contains { $0.process.isMine } && !processes.contains { $0.process.pid == me }
        }
    }

    /// What is left of these, with all they have started since. An app that was opened again goes by the same name, but isn't among them.
    public func only(_ meant: Set<MacProcess.ID>) -> MacMoment.Share {
        let known = Dictionary(processes.map { ($0.process.id, $0) }) { a, _ in a }, byNumber = Dictionary(processes.map { ($0.process.pid, $0) }) { a, _ in a }
        func isMeant(_ part: MacMoment.Part) -> Bool {
            var last = part, steps = 0
            while !meant.contains(last.process.id) {
                // macOS starts some helpers itself, for the app.
                guard steps < 40, let next = last.starter.flatMap({ known[$0] }) ?? byNumber[last.process.responsible], next.process.id != last.process.id else { return false }
                (last, steps) = (next, steps + 1)
            }
            return true
        }
        var rest = self
        rest.processes = processes.filter(isMeant)
        rest.count = rest.processes.count
        return rest
    }

    /// `apps` are those macOS knows as running apps, by their number, and whether they have anything to show.
    public func way(apps: [Int32: Bool]) -> Way {
        if case .app = group.kind, processes.contains(where: { apps[$0.process.pid] != nil }) { return .ask }
        return .stop
    }

    /// Who is asked to close, and who is told by a signal. Whoever is asked never gets a signal as well.
    public func whom(_ way: Way, apps: [Int32: Bool], me: Int32 = getpid()) -> (asked: [MacProcess], told: [MacProcess]) {
        guard canEnd(me: me) else { return ([], []) }
        let mine = processes.map(\.process).filter { $0.isMine && $0.pid > 1 }
        guard case .app = group.kind else { return way == .ask ? ([], []) : ([], mine) }
        let known = mine.filter { apps[$0.pid] != nil }
        switch way {
        case .ask:
            // A page of a browser would go before the browser has asked. It leaves together with it.
            let seen = known.filter { apps[$0.pid] == true }
            return (seen.isEmpty ? known : seen, [])
        // The shells in a terminal end with it, and what holds sessions together goes on.
        case .stop, .force: return (known, mine.filter { apps[$0.pid] == nil && !MacGroup.isShell($0) })
        }
    }
}

/// What somebody has ended, until it is really gone, and for a while after.
public struct MacEndings: Sendable {
    private struct Ending { var since: Date, processes: Set<MacProcess.ID>, isGone = false }
    private var endings: [String: Ending] = [:], back: [String: Date] = [:]
    /// So long it may take. Then it can be forced.
    public static let patience = 8.0
    /// Somebody has answered Cancel, or simply goes on with it. Then nothing is closing any more.
    static let end = 60.0
    static let watched = 120.0

    public enum State: Hashable, Sendable { case closing, stuck, back }
    public init() {}

    public func state(of id: String, at now: Date = .now) -> State? {
        if let ending = endings[id], !ending.isGone {
            let time = now.timeIntervalSince(ending.since)
            if time < Self.end { return time > Self.patience ? .stuck : .closing }
        }
        return back[id].map { now.timeIntervalSince($0) < Self.watched } == true ? .back : nil
    }

    /// Which processes that is about.
    public func processes(of id: String) -> Set<MacProcess.ID>? { endings[id].flatMap { $0.isGone ? nil : $0.processes } }

    public mutating func begin(_ share: MacMoment.Share, at now: Date = .now) {
        endings[share.id] = Ending(since: now, processes: Set(share.processes.map(\.process.id)))
        back[share.id] = nil
    }

    /// After every look.
    public mutating func look(at shares: [MacMoment.Share], now: Date = .now) {
        back = back.filter { now.timeIntervalSince($0.value) < Self.watched }
        for (id, ending) in endings {
            let here = Set(shares.first { $0.id == id }?.processes.map(\.process.id) ?? [])
            if ending.isGone {
                // A helper that was started at the last moment is gone by the next look. What is still there has come back.
                if now.timeIntervalSince(ending.since) > Self.watched { endings[id] = nil } else if !here.isEmpty { (endings[id], back[id]) = (nil, now) }
            } else if here.isDisjoint(with: ending.processes) {
                endings[id] = Ending(since: now, processes: [], isGone: true)
            } else if now.timeIntervalSince(ending.since) >= Self.end { endings[id] = nil }
        }
    }
}

/// The rows of the list.
extension MacMoment {
    /// What has begun to matter since `rows` were put together, and all that the headline can name. It comes after them, so that none of them moves.
    public func newcomers(to rows: [Share]) -> [Share] {
        let known = Set(rows.map(\.id))
        let named = Set((busy >= Self.much ? shares.prefix(3) : []).map(\.id))
        return shares.filter { !known.contains($0.id) && ($0.cpu >= 0.05 || $0.memory >= 400 * 1_048_576 || named.contains($0.id)) }
    }

    /// The ones that make a difference, and those in `keeping`.
    public func rows(byMemory: Bool, all: Bool = false, keeping: Set<String> = []) -> [Share] {
        let sorted = byMemory ? shares.sorted { ($0.memory, $1.id) > ($1.memory, $0.id) } : shares
        return sorted.enumerated().filter { place, share in
            all || place < 4 || share.cpu >= 0.01 || share.memory >= 400 * 1_048_576 || keeping.contains(share.id)
        }.map(\.element)
    }

    /// Exactly these rows with the numbers of now. One that is gone stays where it was, with nothing in it.
    public func updated(_ rows: [Share]) -> [Share] {
        let now = Dictionary(shares.map { ($0.id, $0) }) { a, _ in a }
        return rows.map { now[$0.id] ?? Share(group: $0.group, cpu: 0, memory: 0) }
    }
}

extension MacMoment.Share {
    /// The largest processes in it, or the same ones as in `held` with the numbers of now.
    public func parts(_ limit: Int, as held: MacMoment.Share? = nil) -> [MacMoment.Part] {
        guard let held else { return Array(processes.prefix(limit)) }
        let now = Dictionary(processes.map { ($0.process.id, $0) }) { a, _ in a }
        return held.processes.prefix(limit).map { old in
            if let one = now[old.process.id] { return one }
            var process = old.process
            process.memory = 0
            return MacMoment.Part(process: process, cpu: 0)
        }
    }
}
