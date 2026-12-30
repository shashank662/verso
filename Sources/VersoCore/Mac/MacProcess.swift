import Darwin
import Foundation

/// One process, as far as macOS lets anybody see it.
public struct MacProcess: Hashable, Sendable {
    public var pid: Int32, parent: Int32
    /// Numbers are given out again. Together with when it was started, one is really the same.
    public var started: UInt64
    public var path: String
    /// Whose work it does: the browser for a page, the terminal for a command.
    public var responsible: Int32
    /// Only one's own can be measured closely, and ended.
    public var isMine: Bool
    /// Seconds of one core it has worked itself since it was started.
    public var cpu: Double
    /// Those of what it had started, handed over all at once when it collects one that has finished.
    public var inherited: Double
    public var memory: Double
    /// Where a command was started.
    public var folder: String
    /// Finished, but whoever has started it hasn't collected it yet. Only its time still counts.
    public var isOver: Bool

    public init(pid: Int32, parent: Int32 = 1, started: UInt64 = 0, path: String, responsible: Int32? = nil, isMine: Bool = true, cpu: Double = 0, inherited: Double = 0, memory: Double = 0, folder: String = "", isOver: Bool = false) {
        (self.pid, self.parent, self.started, self.path, self.responsible) = (pid, parent, started, path, responsible ?? pid)
        (self.isMine, self.cpu, self.inherited, self.memory, self.folder, self.isOver) = (isMine, cpu, inherited, memory, folder, isOver)
    }

    public struct ID: Hashable, Sendable { public var pid: Int32, started: UInt64 }
    public var id: ID { ID(pid: pid, started: started) }
    public var name: String { path.split(separator: "/").last.map(String.init) ?? "?" }
}

/// Everything at one moment.
public struct MacReading: Sendable {
    public enum Pressure: Int, Comparable, Sendable { case normal = 1, tight = 2, full = 4; public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue } }
    public var date: Date
    /// Seconds since the Mac was started, without the time it slept.
    public var clock: Double
    /// Seconds all cores together have worked since then, whoever it was for.
    public var worked: Double
    public var cores: Int
    public var processes: [MacProcess]
    public var memoryUsed = 0.0, memory = 0.0, swap = 0.0
    public var pressure = Pressure.normal

    public init(date: Date, clock: Double, worked: Double, cores: Int, processes: [MacProcess]) {
        (self.date, self.clock, self.worked, self.cores, self.processes) = (date, clock, worked, cores, processes)
    }

    /// Asleep in between, or somebody has set the time. Either way the two looks say nothing about the time between them.
    public func isApart(from old: MacReading) -> Bool { clock < old.clock || abs(date.timeIntervalSince(old.date) - (clock - old.clock)) > 5 }
    /// macOS itself can't always be asked.
    var knowsOthers: Bool { processes.contains { !$0.isMine } }
}

/// Asks the kernel. A look at some 700 processes takes about 60 ms of processor time, half of it in `ps`, and none of it on the main thread.
public actor MacReader {
    private struct Known { var started: UInt64, path: String, responsible: Int32, folder: String }
    private var known: [Int32: Known] = [:]
    private var ticks: [UInt32] = [], worked = 0.0
    private let me = getuid()
    private let tick: Double = { var base = mach_timebase_info_data_t(); mach_timebase_info(&base); return Double(base.numer) / Double(base.denom) / 1e9 }()
    /// What the Activity Monitor goes by as well. Should a later macOS not have it any more, the parents have to do.
    private let responsible: (@convention(c) (Int32) -> Int32)? = {
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(found, to: (@convention(c) (Int32) -> Int32).self)
    }()

    /// `ps` may look at every process, and this app may not.
    private let list: @Sendable () -> String?
    private let patience: Double
    private var isListing = false

    init(list: @escaping @Sendable () -> String?, patience: Double) { (self.list, self.patience) = (list, patience) }
    public init() {
        self.init(list: {
            let output = Shell.call("/bin/ps", ["-axo", "pid=,uid=,time=,rss=,comm="], timeout: 5)
            return output.status == 0 ? output.out : nil
        }, patience: 7)
    }

    public func read() async -> MacReading? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        // Some more can be started between the two calls.
        var pids = [Int32](repeating: 0, count: Int(count) + 100)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard found > 0 else { return nil }
        var processes: [MacProcess] = [], seen: [Int32: Known] = [:]
        for pid in pids.prefix(Int(found)) where pid > 0 {
            guard let process = look(at: pid) else { continue }
            seen[pid] = known[pid]
            processes.append(process)
        }
        known = seen
        if let list = await others() { processes += Self.others(in: list, but: me) }
        guard let now = Self.ticks() else { return nil }
        worked += Self.seconds(from: ticks, to: now)
        ticks = now
        var reading = MacReading(date: .now, clock: ProcessInfo.processInfo.systemUptime, worked: worked, cores: max(1, ProcessInfo.processInfo.activeProcessorCount), processes: processes)
        Self.measureMemory(&reading)
        return reading
    }

    private func look(at pid: Int32) -> MacProcess? {
        var use = rusage_info_v4()
        let isRead = withUnsafeMutablePointer(to: &use) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        guard isRead == 0 else { return nil }
        var brief = proc_bsdshortinfo()
        // The 1 also finds those that have finished and wait to be collected.
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 1, &brief, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0, brief.pbsi_uid == me else { return nil }
        let started = use.ri_proc_start_abstime, isOver = brief.pbsi_status == UInt32(SZOMB)
        if known[pid]?.started != started { known[pid] = nil }
        if !isOver { learn(pid, started) }
        guard isOver || known[pid] != nil else { return nil }
        let known = known[pid] ?? Known(started: started, path: "", responsible: pid, folder: "")
        return MacProcess(pid: pid, parent: Int32(bitPattern: brief.pbsi_ppid), started: started, path: known.path, responsible: known.responsible,
                          cpu: (Double(use.ri_user_time) + Double(use.ri_system_time)) * tick, inherited: (Double(use.ri_child_user_time) + Double(use.ri_child_system_time)) * tick,
                          memory: isOver ? 0 : Double(use.ri_phys_footprint), folder: known.folder, isOver: isOver)
    }

    /// A process can turn into another program and keep its number and its start. So the path is asked for every time, and the rest only
    /// when that has changed. A shell also goes from folder to folder.
    private func learn(_ pid: Int32, _ started: UInt64) {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let isFound = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0
        let path = isFound ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : known[pid]?.path ?? Self.startPath(of: pid)
        guard let path else { return }
        let isSame = known[pid]?.path == path
        if isSame, !MacGroup.isShell(path) { return }
        var places = proc_vnodepathinfo()
        let hasFolder = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &places, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0
        let folder = hasFolder ? withUnsafeBytes(of: &places.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } : ""
        let whose = isSame ? known[pid]?.responsible ?? pid : responsible?(pid) ?? pid
        known[pid] = Known(started: started, path: path, responsible: whose > 0 ? whose : pid, folder: folder)
    }

    /// Where a program was that has been updated or deleted since it was started. The first thing in what macOS has kept of its start is
    /// the path, and nothing after that is looked at.
    private static func startPath(of pid: Int32) -> String? {
        var most: Int32 = 0, length = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.argmax", &most, &length, nil, 0) == 0, most > 0 else { return nil }
        var request = [CTL_KERN, KERN_PROCARGS2, pid], size = Int(most), buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &buffer, &size, nil, 0) == 0, size > 4, size <= buffer.count else { return nil }
        let path = String(decoding: buffer[4..<size].prefix { $0 != 0 }, as: UTF8.self)
        return path.isEmpty ? nil : path.contains("/") ? path : "./" + path
    }

    /// The number can belong to somebody else by now.
    public nonisolated static func isStillThere(_ process: MacProcess) -> Bool {
        var use = rusage_info_v4()
        let isRead = withUnsafeMutablePointer(to: &use) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process.pid, RUSAGE_INFO_V4, $0) } }
        return isRead == 0 && use.ri_proc_start_abstime == process.started
    }

    /// nil when there is no answer in time. One that hangs is never joined by a second one, and holds up nobody.
    private func others() async -> String? {
        guard !isListing else { return nil }
        isListing = true
        let list = list, patience = patience
        let answers = AsyncStream<String?>.makeStream(bufferingPolicy: .bufferingOldest(1))
        DispatchQueue.global(qos: .utility).async {
            let found = list()
            answers.continuation.yield(found)
            Task { await self.isDone() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + patience) { answers.continuation.yield(nil) }
        for await answer in answers.stream { return answer }
        return nil
    }

    private func isDone() { isListing = false }

    static func others(in list: String, but me: UInt32) -> [MacProcess] {
        list.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]), let user = UInt32(parts[1]), user != me, let cpu = seconds(parts[2]), let memory = Double(parts[3]) else { return nil }
            return MacProcess(pid: pid, path: parts[4].trimmingCharacters(in: .whitespaces), isMine: false, cpu: cpu, memory: memory * 1024)
        }
    }

    /// "1-02:03:04", "123:45.67" or "0:00.02".
    static func seconds(_ text: Substring) -> Double? {
        let days = text.split(separator: "-", omittingEmptySubsequences: false)
        let clock = (days.last ?? "").split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
        guard !clock.contains(nil), days.count < 3, let day = days.count == 2 ? Double(days[0]) : 0 else { return nil }
        return clock.reduce(0) { $0 * 60 + ($1 ?? 0) } + day * 86400
    }

    /// Each kind of work is counted in 32 bits, which start again from nothing after some weeks.
    static func seconds(from old: [UInt32], to new: [UInt32]) -> Double {
        let ticks = old.isEmpty ? new.map(Double.init) : zip(old, new).map { Double($1 &- $0) }
        return ticks.reduce(0, +) / Double(sysconf(_SC_CLK_TCK))
    }

    private static func ticks() -> [UInt32]? {
        var load = host_cpu_load_info(), size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let isRead = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size) } }
        guard isRead == KERN_SUCCESS else { return nil }
        // In hundredths of a second: at work for somebody, for macOS, and at low priority.
        return [load.cpu_ticks.0, load.cpu_ticks.1, load.cpu_ticks.3]
    }

    private static func measureMemory(_ reading: inout MacReading) {
        var pages = vm_statistics64(), size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let isRead = withUnsafeMutablePointer(to: &pages) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics64(host, HOST_VM_INFO64, $0, &size) } }
        reading.memory = Double(ProcessInfo.processInfo.physicalMemory)
        if isRead == KERN_SUCCESS {
            // What apps have, what macOS can't put away, and what is squeezed together. The rest is only kept because nobody needs the room.
            let apps = Double(pages.internal_page_count) - Double(pages.purgeable_count)
            reading.memoryUsed = min(reading.memory, max(0, apps + Double(pages.wire_count) + Double(pages.compressor_page_count)) * Double(getpagesize()))
        }
        var level: Int32 = 0, length = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0 { reading.pressure = .init(rawValue: Int(level)) ?? .normal }
        var swap = xsw_usage()
        length = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0 { reading.swap = Double(swap.xsu_used) }
    }
}
