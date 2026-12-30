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
    /// Seconds of one core since it was started, with those of helpers that have finished since.
    public var cpu: Double
    public var memory: Double
    /// Where a command was started.
    public var folder: String

    public init(pid: Int32, parent: Int32 = 1, started: UInt64 = 0, path: String, responsible: Int32? = nil, isMine: Bool = true, cpu: Double = 0, memory: Double = 0, folder: String = "") {
        (self.pid, self.parent, self.started, self.path, self.responsible) = (pid, parent, started, path, responsible ?? pid)
        (self.isMine, self.cpu, self.memory, self.folder) = (isMine, cpu, memory, folder)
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
}

/// Asks the kernel. A look at some 700 processes takes a few milliseconds.
public actor MacReader {
    private struct Known { var started: UInt64, path: String, responsible: Int32, folder: String }
    private var known: [Int32: Known] = [:]
    private let me = getuid()
    private let tick: Double = { var base = mach_timebase_info_data_t(); mach_timebase_info(&base); return Double(base.numer) / Double(base.denom) / 1e9 }()
    /// What the Activity Monitor goes by as well. Should a later macOS not have it any more, the parents have to do.
    private let responsible: (@convention(c) (Int32) -> Int32)? = {
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(found, to: (@convention(c) (Int32) -> Int32).self)
    }()

    public init() {}

    /// `all` also asks `ps` for what belongs to macOS itself. That costs more, so only while somebody is looking.
    public func read(all: Bool) async -> MacReading? {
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
        if all { processes += await others() }
        guard let worked = Self.worked() else { return nil }
        var reading = MacReading(date: .now, clock: ProcessInfo.processInfo.systemUptime, worked: worked, cores: max(1, ProcessInfo.processInfo.activeProcessorCount), processes: processes)
        Self.measureMemory(&reading)
        return reading
    }

    private func look(at pid: Int32) -> MacProcess? {
        var use = rusage_info_v4()
        let isRead = withUnsafeMutablePointer(to: &use) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        guard isRead == 0 else { return nil }
        var brief = proc_bsdshortinfo()
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &brief, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0, brief.pbsi_uid == me else { return nil }
        let started = use.ri_proc_start_abstime
        if known[pid]?.started != started {
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
            var places = proc_vnodepathinfo()
            let hasFolder = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &places, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0
            let folder = hasFolder ? withUnsafeBytes(of: &places.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } : ""
            let whose = responsible?(pid) ?? pid
            known[pid] = Known(started: started, path: String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self), responsible: whose > 0 ? whose : pid, folder: folder)
        }
        guard let known = known[pid] else { return nil }
        let time = Double(use.ri_user_time) + Double(use.ri_system_time) + Double(use.ri_child_user_time) + Double(use.ri_child_system_time)
        return MacProcess(pid: pid, parent: Int32(bitPattern: brief.pbsi_ppid), started: started, path: known.path, responsible: known.responsible, cpu: time * tick,
                          memory: Double(use.ri_phys_footprint), folder: known.folder)
    }

    /// The number can belong to somebody else by now.
    public nonisolated static func isStillThere(_ process: MacProcess) -> Bool {
        var use = rusage_info_v4()
        let isRead = withUnsafeMutablePointer(to: &use) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process.pid, RUSAGE_INFO_V4, $0) } }
        return isRead == 0 && use.ri_proc_start_abstime == process.started
    }

    /// `ps` may look at every process, and this app may not.
    private func others() async -> [MacProcess] {
        let output = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: Shell.call("/bin/ps", ["-axo", "pid=,uid=,time=,rss=,comm="], timeout: 5)) }
        }
        return output.status == 0 ? Self.others(in: output.out, but: me) : []
    }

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

    private static func worked() -> Double? {
        var load = host_cpu_load_info(), size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let isRead = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size) } }
        guard isRead == KERN_SUCCESS else { return nil }
        // In hundredths of a second: at work for somebody, for macOS, and at low priority.
        return (Double(load.cpu_ticks.0) + Double(load.cpu_ticks.1) + Double(load.cpu_ticks.3)) / Double(sysconf(_SC_CLK_TCK))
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
