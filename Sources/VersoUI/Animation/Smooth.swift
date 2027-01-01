import AppKit
import CryptoKit
import VersoCore

/// Drawing zero is the figure at rest. Split a round inside the last hold so the next one can start
/// with a swing back to the first drawing, or with a return to rest.
struct Timeline: Codable, Equatable, Sendable {
    struct Picture: Codable, Hashable, Sendable {
        var from: Int, to: Int, eighth: Int
        /// Half an eighth further. Films from before there were so many pictures don't have it.
        var half: Bool?
        init(_ from: Int, _ to: Int? = nil, _ eighth: Int = 0) { self.from = from; self.to = to ?? from; self.eighth = eighth }
        init(_ from: Int, _ to: Int, sixteenth: Int) { (self.from, self.to, eighth, half) = (from, to, sixteenth / 2, sixteenth % 2 == 1 ? true : nil) }
        /// How far it is on its way. Zero is the drawing itself.
        var sixteenth: Int { eighth * 2 + (half == true ? 1 : 0) }
    }
    struct Step: Codable, Equatable, Sendable {
        var picture: Picture, seconds: Double
    }
    var first = [Step](), again = [Step](), end = [Step]()
    var beats = [Double](), lead = 0.0
    struct Swing: Codable, Equatable, Sendable {
        var out: Double, back: Double
        /// Up to sixty pictures a second, and hardly a stop at the drawings in between.
        var isFine = false
        static let allowed = 0.05...0.4
    }
    var swing: Swing?
    func length(rounds: Int) -> Double {
        first.map(\.seconds).reduce(0, +) + again.map(\.seconds).reduce(0, +) * Double(rounds - 1) + end.map(\.seconds).reduce(0, +)
    }
    func pace(rounds: Int?) -> Double {
        guard let rounds else { return 1 }
        return min(1, Pose.longest / length(rounds: rounds))
    }
    var pictures: Set<Picture> { Set((first + again + end).map(\.picture)) }
    static let eighths = [[], [4], [2, 6], [2, 4, 6], [1, 3, 5, 7], [1, 2, 4, 6, 7], [1, 2, 3, 5, 6, 7], Array(1...7)]

    private static func change(_ a: Int, _ b: Int, _ time: Double, rate: Double = 30, isFine: Bool = false) -> [Step] {
        if a == b { return [Step(picture: Picture(a), seconds: time)] }
        guard time > 0 else { return [] }
        if isFine {
            let count = min(15, max(1, Int((time * 60).rounded())))
            return (1...count).map { Step(picture: Picture(a, b, sixteenth: Int((16 * Double($0) / Double(count + 1)).rounded())), seconds: time / Double(count)) }
        }
        let phases = eighths[min(7, max(1, Int((time * rate).rounded())))]
        return phases.map { Step(picture: Picture(a, b, $0), seconds: time / Double(phases.count)) }
    }

    /// A hand that goes up starts slowly and arrives slowly. In between it is fastest, and that is where the pictures are softest.
    private static func eased(_ a: Int, _ b: Int, _ time: Double, isFine: Bool) -> [Step] {
        func reached(_ part: Double) -> Double { 0.5 - sin(asin(1 - 2 * part) / 3) }
        // Never more than the screen can show.
        let parts = isFine && time >= 0.2 ? 16 : 8, edge = 0.5 / Double(parts), whole = reached(1 - edge) - reached(edge)
        return (1..<parts).map { Step(picture: Picture(a, b, sixteenth: $0 * 16 / parts), seconds: time * (reached(Double($0) / Double(parts) + edge) - reached(Double($0) / Double(parts) - edge)) / whole) }
    }

    /// With a `swing`, the way out of the resting picture and back into it takes as long as it says, however short the beats are.
    static func move(_ times: [Double], rounds: Int?, swing: Swing? = nil) -> Timeline {
        var result = Timeline()
        result.swing = swing
        // Standing still for a moment at every drawing is what makes a fast move stutter.
        let n = times.count, beats = [0.3] + times, isFine = swing?.isFine == true
        // One refresh at either end makes the first and last picture exactly the one in the icon.
        let refresh = 1.0 / 60
        /// Half of the way to the next drawing. The drawing itself is the sharpest picture, so it has to be there for one refresh.
        /// A beat with no room for two refreshes goes straight on to the next drawing, or there would be more than sixty pictures a second.
        func half(of beat: Double) -> Double {
            guard beat * 60 >= 1.95 else { return 0 }
            return min(0.14, isFine ? max(0.3 * beat, min(0.45 * beat, (beat - refresh) / 2)) : 0.3 * beat)
        }
        func half(_ a: Int, _ b: Int) -> Double { half(of: min(beats[a], beats[b])) }
        let tail = half(of: beats[n])
        result.lead = refresh + (swing?.out ?? 2 * half(0, 1)) - half(0, 1)
        result.beats = times
        func round(after previous: Int) -> [Step] {
            var steps = [Step]()
            for i in 1...n {
                let before = i == 1 ? previous : i - 1
                let after = i == n ? tail : half(i, i + 1)
                steps += previous == 0 && i == 1 && swing != nil ? eased(0, 1, swing!.out, isFine: isFine) : change(before, i, 2 * half(before, i), isFine: isFine)
                steps.append(Step(picture: Picture(i), seconds: beats[i] - half(before, i) - after))
            }
            return steps
        }
        result.first = [Step(picture: Picture(0), seconds: refresh)] + round(after: 0)
        func remainder(_ next: Int) -> [Step] {
            let left = tail - half(n, next)
            return left > 0 ? [Step(picture: Picture(n), seconds: left)] : []
        }
        if rounds != 1 { result.again = remainder(1) + round(after: n) }
        result.end = remainder(0) + (swing.map { eased(n, 0, $0.back, isFine: isFine) } ?? change(n, 0, 2 * half(n, 0))) + [Step(picture: Picture(0), seconds: refresh)]
        return result
    }

    static let gesture: Timeline = {
        var steps = change(0, 4, 0.2, rate: 20), previous = 4
        for (frame, _) in Resting.gesture {
            if previous == 6 && frame == 5 { steps += change(5, 6, 0.15, rate: 20).reversed() }
            else if previous != frame { steps += change(previous, frame, 0.15, rate: 20) }
            steps.append(Step(picture: Picture(frame), seconds: frame == 4 || frame == 7 ? 0.1 : 0.15))
            previous = frame
        }
        return Timeline(first: steps + change(7, 0, 0.2, rate: 20))
    }()
}

struct Film: Sendable {
    let timeline: Timeline
    let pictures: [Timeline.Picture: CGImage]

    func frames(_ steps: [Timeline.Step]) -> IconFrames {
        IconFrames(images: steps.map { pictures[$0.picture]! }, durations: steps.map(\.seconds), scale: 2)
    }
}

/// Only finished pictures cross the process boundary. Read them for one performance, then let them go.
struct SmoothJob: Codable, Hashable, Sendable {
    static let version = 1
    /// Points of all pictures of a film together, which is 64 MB while it plays.
    static let room = 4_194_304.0
    let root: URL
    var idle: String, outfit: String?, move: String? = nil, pose: String? = nil, size: Double, cartoon: Bool, background: String
    var home: Home { Home(root: root) }
    var name: String {
        var parts = [String(Self.version), idle, outfit ?? "", move ?? "", pose ?? "", String(size), String(cartoon), background]
        // Refit transitions made from the older, softer resting pictures.
        if idle.hasSuffix(Resting.mark) { parts.append("rest-2") }
        if pose == Pose.held.rawValue { parts += ["face-fit-1", "swing-1"] }
        if cartoon { parts.append("cartoon-1") }
        // From before the arms had time to go up, and from before there were pictures enough for it.
        if move != nil, pose != Pose.held.rawValue { parts.append("swing-3") }
        // From before there could be 32 drawings of 30 ms. A move drawn again with more of them may still have its old name.
        if move != nil { parts.append("drawings-32") }
        return SHA256.hash(data: Data(parts.joined(separator: "\0").utf8)).map { String(format: "%02x", $0) }.joined()
    }
    var file: URL { home.ready.appending(path: name + ".plist") }
    var note: URL { home.ready.appending(path: name + ".failed") }
    /// One for all of them. What crashes once would crash for every move, and each time leave a report behind.
    var crash: URL { home.ready.appending(path: "crash.failed") }

    struct Archive: Codable {
        var version = SmoothJob.version
        var frame: CGRect, stance: Stance, timeline: Timeline
        var png: [Timeline.Picture: Data]
    }

    private static func isFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    static func write(_ data: Data, to file: URL) throws {
        let folder = file.deletingLastPathComponent(), manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard isFolder(folder) else { throw IconProblem.unreadable }
        if let mode = try manager.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, mode & 0o077 != 0 {
            try manager.setAttributes([.posixPermissions: mode & 0o700], ofItemAtPath: folder.path)
        }
        let temporary = file.appendingPathExtension("part")
        // Never follow or truncate a file somebody else left here.
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw IconProblem.unreadable }
        defer { unlink(temporary.path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(temporary.path, file.path) == 0 else { throw IconProblem.unreadable }
    }

    func read() -> Act? {
        guard Self.isFolder(home.ready), let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), info.isRegularFile == true else { return nil }
        func decode() -> Act? {
            guard (info.fileSize ?? 0) <= 64 << 20, let data = try? Data(contentsOf: file),
                  let archive = try? PropertyListDecoder().decode(Archive.self, from: data), archive.version == Self.version else { return nil }
            let frame = archive.frame, stance = archive.stance, line = archive.timeline, occasion = pose.flatMap(Pose.init)
            guard [frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, stance.height, stance.bottom, stance.middle].allSatisfy({ abs($0) < 2048 }),
                  frame.size.width > 0, frame.size.height > 0, stance.height > 0 else { return nil }
            if let occasion {
                guard (1...IconLoader.maxDrawings).contains(line.beats.count), line.beats.allSatisfy({ $0 > 0 && $0 <= 3600 }), line.swing.map({ Timeline.Swing.allowed.contains($0.out) && Timeline.Swing.allowed.contains($0.back) }) ?? true,
                      line == Timeline.move(line.beats, rounds: occasion.rounds, swing: line.swing) else { return nil }
            } else if line != .gesture { return nil }
            let keys = line.pictures
            guard keys == Set(archive.png.keys), frame.width * frame.height * Double(keys.count) <= Self.room else { return nil }
            var pictures: [Timeline.Picture: CGImage] = [:]
            for (key, png) in archive.png {
                guard let source = CGImageSourceCreateWithData(png as CFData, nil), CGImageSourceGetType(source) as String? == "public.png",
                      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      info[kCGImagePropertyPixelWidth] as? Double == frame.width * 2, info[kCGImagePropertyPixelHeight] as? Double == frame.height * 2,
                      let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
                pictures[key] = image
            }
            let film = Film(timeline: line, pictures: pictures)
            if occasion == nil { return Act.gesture(film.frames(line.first), stance: stance, film: film) }
            let frames = IconFrames(images: line.beats.indices.map { pictures[.init($0 + 1)]! }, durations: line.beats, scale: 2)
            return Act(frames: frames, frame: frame, stance: stance, body: line.beats.count == 7 ? occasion.flatMap(Choreography.of) : nil, isOneWay: occasion?.isOneWay == true, smooth: film)
        }
        let act = autoreleasepool(invoking: decode)
        if act == nil { unlink(file.path) }
        return act
    }
}

extension SmoothJob {
    // Local builds often have the same bundle version. The executable's date changes on every rebuild.
    static let build = Data("\(ProcessInfo.processInfo.operatingSystemVersionString) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "") \(Bundle.main.executableURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970 } ?? 0)".utf8)

    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    func prepare(now: Date = .now) -> Bool {
        guard !exists else { return false }
        for mark in [note, crash] {
            guard let info = try? mark.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]) else { continue }
            guard info.isRegularFile == true, (info.fileSize ?? 0) < 4096 else { return false }
            // It may only have been a busy Mac or an empty battery, so another try after a few days. Never after a crash.
            let isOld = mark == note && now.timeIntervalSince(info.contentModificationDate ?? now) > 3 * 86400
            guard isOld || (try? Data(contentsOf: mark)) != Self.build else { return false }
        }
        if let move, IconLoader.drawingSize(home.icon.appending(path: move)) == nil { return false }
        // Leave the note first. Even if the helper dies before it can say anything, it won't be launched again.
        do { try Self.write(Self.build, to: note); return true } catch { return false }
    }

    /// Films of the other characters stay as long as there is room for them. The ones that were worn last go last.
    static let roomForOthers = 1 << 30

    /// `wanted` is what the figure on the screen needs. What nobody needs any more goes after three days.
    func tidy(keeping wanted: Set<String>, others: Set<String> = [], room: Int = roomForOthers, now: Date = .now) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard Self.isFolder(home.ready), let files = try? FileManager.default.contentsOfDirectory(at: home.ready, includingPropertiesForKeys: Array(keys)) else { return }
        var waiting: [(file: URL, date: Date, size: Int)] = []
        for file in files {
            guard let match = file.lastPathComponent.wholeMatch(of: /([a-f0-9]{64})\.(plist|failed)(\.part)?/),
                  let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true, let date = info.contentModificationDate else { continue }
            let name = String(match.1), age = now.timeIntervalSince(date)
            if match.3 == nil, wanted.contains(name) {
                // Worn today.
                if match.2 == "plist", age > 86400 { try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path) }
            } else if match.3 == nil, others.contains(name) {
                if match.2 == "plist" { waiting.append((file, date, info.fileSize ?? 0)) }
            } else if age > 3 * 86400 { unlink(file.path) }
        }
        var used = 0
        for (file, _, size) in waiting.sorted(by: { $0.date > $1.date }) {
            used += size
            if used > room { unlink(file.path) }
        }
    }
}

/// One helper at a time, even when the previous one is still on its way out.
@MainActor
final class Smoothing {
    var delay = Duration.seconds(4), timeout = Duration.seconds(60)
    var configure: (Process) -> Void = { _ in }
    private(set) var process: Process?
    private var later: Task<Void, Never>?, worker: Task<Void, Never>?
    private var queue = [SmoothJob](), current: SmoothJob?
    private var wanted = Set<String>()
    private var otherLooks: Task<Set<String>, Never>?

    func stop() {
        later?.cancel()
        queue.removeAll()
        worker?.cancel()
        if let process, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            // On quit the main loop may be gone by the time the child exits.
            if let current { unlink(current.note.path) }
        }
    }

    func plan(_ jobs: [SmoothJob], keeping names: Set<String>, others: [SmoothJob]) {
        later?.cancel()
        wanted = names
        otherLooks = Task.detached(priority: .utility) { Set(others.map(\.name)) }
        queue.removeAll()
        if let current, !names.contains(current.name) { stop() }
        guard !jobs.isEmpty else { return }
        later = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            for job in jobs { self?.request(job) }
        }
    }

    func request(_ job: SmoothJob) {
        guard job != current, !queue.contains(job) else { return }
        wanted.insert(job.name)
        queue.append(job)
        next()
    }

    private func next() {
        guard worker == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        current = job
        worker = Task(priority: .utility) {
            defer { worker = nil; current = nil; next() }
            let started = await Task.detached(priority: .utility, operation: { job.prepare() }).value
            if started {
                let worked = !Task.isCancelled ? await run(job) : false
                if worked || Task.isCancelled { unlink(job.note.path) }
                unlink(job.file.appendingPathExtension("part").path)
            }
            // Once, after the last of them, also when all of them were there already.
            guard queue.isEmpty, !Task.isCancelled else { return }
            await Task.detached(priority: .utility) { [wanted, otherLooks] in
                job.tidy(keeping: wanted, others: await otherLooks?.value ?? [])
            }.value
        }
    }

    private func run(_ job: SmoothJob) async -> Bool {
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        guard let data = try? JSONEncoder().encode(job) else { return false }
        child.arguments = [SmoothJob.argument, data.base64EncodedString()]
        child.qualityOfService = .utility
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        configure(child)
        process = child
        let limit = Task { [timeout] in
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled, child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
        defer { limit.cancel(); process = nil }
        return await withCheckedContinuation { done in
            child.terminationHandler = { child in
                // Not one that was told to stop.
                if child.terminationReason == .uncaughtSignal, ![SIGKILL, SIGTERM, SIGINT, SIGHUP, SIGALRM].contains(child.terminationStatus) { try? SmoothJob.write(SmoothJob.build, to: job.crash) }
                done.resume(returning: child.terminationReason == .exit && child.terminationStatus == 0)
            }
            do { try child.run() } catch { done.resume(returning: false) }
        }
    }
}
