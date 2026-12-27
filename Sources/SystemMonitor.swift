import Darwin
import Foundation
import IOKit

/// One look at the Mac. Shares go from 0 to 1.
struct SystemLoad: Equatable, Sendable {
    /// What macOS itself says about memory. A high share alone is normal and not a problem.
    enum Pressure: Int32, Sendable { case normal = 1, warning = 2, critical = 4 }
    struct App: Equatable, Sendable {
        let name: String
        let processor: Double
        var memory: UInt64 = 0
        var path = ""
    }
    struct Network: Equatable, Sendable {
        /// Bytes per second across the Mac's physical interfaces.
        let download: Double
        let upload: Double
    }

    var processor = 0.0
    var memory = 0.0
    var usedMemory: UInt64 = 0
    var pressure = Pressure.normal
    /// Degrees Celsius. Some Macs don't report it.
    var temperature: Double?
    /// The app that keeps the processor busiest. Only the page asks for it.
    var busiest: App?
    var topCPU: [App] = []
    var topMemory: [App] = []
    var network: Network?
}

/// Measures only while the numbers are on the screen: in the menu bar or on the open page.
@MainActor
final class SystemMonitor: ObservableObject {
    static let samples = 40

    @Published private(set) var load: SystemLoad?
    @Published private(set) var history: [SystemLoad] = []
    struct Plan: Equatable, Sendable {
        let period:TimeInterval
        let includeApps:Bool
        var includePro = false
    }
    private(set) var active:Plan?
    var suspended = false { didSet { if suspended != oldValue { restart() } } }
    var inDock = false { didSet { if inDock != oldValue { restart() } } }
    var dockInterval: Double = 3 { didSet { if inDock && dockInterval != oldValue { restart() } } }
    var inMenuBar = false { didSet { if inMenuBar != oldValue { restart() } } }
    var homeVisible = false { didSet { if homeVisible != oldValue { restart() } } }
    var onPage = false { didSet { if onPage != oldValue { restart() } } }
    var proVisible = false { didSet { if proVisible != oldValue { restart() } } }

    private let sampler = SystemSampler()
    private let measure: @Sendable (Plan) async -> SystemLoad
    private let pace: Double
    private var loop: Task<Void, Never>?
    private var lastLook = 0.0

    /// The tests replace the source and run faster than real time.
    init(measure: (@Sendable (_ withApps: Bool) async -> SystemLoad)? = nil, pace: Double = 1) {
        if let measure { self.measure = { await measure($0.includeApps) } }
        else { self.measure = { [sampler] in await sampler.sample(withApps: $0.includeApps, pro: $0.includePro) } }
        self.pace = pace
    }

    /// Shows made-up numbers in pictures.
    func preview(_ samples: [SystemLoad]) {
        history = samples
        load = samples.last
    }

    private func restart() {
        let plan:Plan?
        if suspended || !(inDock || inMenuBar || onPage || homeVisible) { plan = nil }
        else {
            let dock = dockInterval.isFinite ? max(1,min(30,dockInterval)):3
            let period = min(onPage || homeVisible ? 1.5:30,inMenuBar ? 3:30,inDock ? dock:30)
            plan = Plan(period:period,includeApps:onPage,includePro:onPage && proVisible)
        }
        if suspended { lastLook = -.infinity }
        guard active != plan else { return }
        if active?.includePro == true && plan?.includePro != true { sampler.endPro() }
        active = plan
        loop?.cancel()
        loop = nil
        guard let plan else { return }
        let delay = plan.period*pace
        let slack = min(0.5,plan.period/10)*pace
        // One subscription serves the menu item, every visible dock and
        // the detail view. A slower consumer does not reset the interval.
        loop = Task { [weak self,measure] in
            var old = true
            if let self { old = ProcessInfo.processInfo.systemUptime-lastLook > 10*pace }
            while !Task.isCancelled {
                let sample = await measure(plan)
                guard !Task.isCancelled else { return }
                if let self {
                    lastLook = ProcessInfo.processInfo.systemUptime
                    load = sample
                    history = (old ? [] : history.suffix(Self.samples-1)) + [sample]
                    old = false
                } else { return }
                do { try await Task.sleep(for:.seconds(delay),tolerance:.seconds(slack)) } catch { return }
            }
        }
    }
    deinit { loop?.cancel() }
}

/// Reads the kernel's counters and the system controller. None of this needs a permission.
final class SystemSampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ua.obriy.notch.monitor", qos: .utility)
    private let host = mach_host_self()
    private var ticks: Ticks?
    private var apps = ProcessTimes()
    private var network: NetworkCounters?
    private var thermometer: Thermometer??
    private var last = (moment: -Double.infinity, wall:Date.distantPast, withApps: false, pro: false)

    func sample(withApps: Bool, pro: Bool = false) async -> SystemLoad {
        await withCheckedContinuation { reply in
            queue.async { [self] in reply.resume(returning: look(withApps: withApps, pro: pro)) }
        }
    }

    /// Forget the baseline even on a quick close and reopen with no intervening readings.
    func endPro() {
        queue.async { [self] in
            network = nil
            apps.clearPaths()
            last.pro = false
        }
    }

    private func look(withApps: Bool, pro: Bool) -> SystemLoad {
        // A share compares two looks. If the last one is missing or old, both happen now.
        let moment = ProcessInfo.processInfo.systemUptime
        let wall = Date()
        let gap = moment-last.moment
        if gap > 12 || abs(wall.timeIntervalSince(last.wall)-gap) > 2 || withApps && !last.withApps || pro && !last.pro {
            ticks = Ticks(host: host)
            if withApps { apps.begin() }
            if pro { network = NetworkCounters.read() }
            Thread.sleep(forTimeInterval: 0.2)
        }
        last = (moment,wall,withApps,pro)
        var load = SystemLoad()
        if let now = Ticks(host: host) {
            if let ticks { load.processor = now.share(since: ticks) }
            ticks = now
        }
        if let used = Self.usedMemory(host) {
            load.usedMemory = used
            load.memory = min(1, Double(used) / Double(ProcessInfo.processInfo.physicalMemory))
        }
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            load.pressure = .init(rawValue: level) ?? .normal
        }
        if thermometer == nil { thermometer = .some(Thermometer()) }
        load.temperature = thermometer??.celsius()
        if withApps { apps.measure(pro: pro, into: &load) }
        if pro {
            let now = NetworkCounters.read()
            load.network = now?.rate(since: network)
            network = now
        }
        return load
    }

    /// The same sum as "Memory Used" in Activity Monitor.
    private static func usedMemory(_ host: mach_port_t) -> UInt64? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        return (app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(getpagesize())
    }
}

/// How long all the cores have worked and rested since the Mac started. The counters wrap around.
struct Ticks {
    var busy: UInt32
    var idle: UInt32

    init(busy: UInt32, idle: UInt32) {
        self.busy = busy
        self.idle = idle
    }

    init?(host: mach_port_t) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        self.init(busy: user &+ system &+ nice, idle: idle)
    }

    func share(since old: Ticks) -> Double {
        let work = Double(busy &- old.busy), rest = Double(idle &- old.idle)
        return work + rest > 0 ? work / (work + rest) : 0
    }
}

/// One pass over process counters serves both the ordinary page and the rankings.
struct ProcessTimes {
    struct Usage {
        let start: UInt64
        let cpu: UInt64
        let memory: UInt64
    }

    struct Snapshot {
        let moment: UInt64
        let processes: [pid_t: Usage]
    }

    private var previous: Snapshot?
    private var paths: [pid_t: String] = [:]

    private static func read() -> Snapshot {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let found = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let now = mach_absolute_time()
        var times: [pid_t: Usage] = [:]
        times.reserveCapacity(max(0, found))
        for pid in pids.prefix(max(0, found)) where pid > 0 {
            var usage = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            // Processes of other users stay out of reach, and that is fine.
            if result == 0 {
                times[pid] = Usage(start: usage.ri_proc_start_abstime, cpu: usage.ri_user_time + usage.ri_system_time,
                                   memory: usage.ri_phys_footprint)
            }
        }
        return Snapshot(moment: now, processes: times)
    }

    mutating func clearPaths() { paths.removeAll() }

    mutating func begin() {
        previous = Self.read()
        clearPaths()
    }

    mutating func measure(pro: Bool, into load: inout SystemLoad) {
        record(Self.read(), cores: ProcessInfo.processInfo.activeProcessorCount, pro: pro, into: &load, path: Self.path)
    }

    mutating func record(_ now: Snapshot, cores: Int, pro: Bool, into load: inout SystemLoad,
                         path: (pid_t) -> String?) {
        // Process and wall times share Mach units. Capacity is the time available across all cores.
        let then = previous?.moment ?? now.moment
        let capacity = now.moment > then ? Double(now.moment - then) * Double(cores) : 0
        var totals: [String: (cpu: Double, memory: UInt64)] = [:]
        var nextPaths: [pid_t: String] = [:]
        for (pid, usage) in now.processes {
            let old = previous?.processes[pid]
            let same = old?.start == usage.start
            var share = 0.0
            if same, let old, usage.cpu > old.cpu, capacity > 0 {
                share = Double(usage.cpu - old.cpu) / capacity
            }
            guard pro || share > 0 else { continue }
            // A PID can be recycled. Cache only for the lifetime of the same process on the Pro page.
            let cached = same ? paths[pid] : nil
            guard let key = cached ?? path(pid).map(Self.app) else { continue }
            if pro { nextPaths[pid] = key }
            totals[key, default: (0, 0)].cpu += share
            if pro { totals[key, default: (0, 0)].memory += usage.memory }
        }
        previous = now
        paths = nextPaths

        func app(_ entry: Dictionary<String, (cpu: Double, memory: UInt64)>.Element) -> SystemLoad.App {
            .init(name: Self.name(entry.key), processor: min(1, entry.value.cpu),
                  memory: entry.value.memory, path: entry.key)
        }
        // Keep the ordinary page's busiest process, including standalone executables.
        if let winner = totals.max(by: { $0.value.cpu < $1.value.cpu }), winner.value.cpu > 0 {
            load.busiest = app(winner)
        }
        guard pro else { return }
        let bundles = totals.filter { $0.key.hasSuffix(".app") }
        load.topCPU = bundles.filter { $0.value.cpu > 0 }.sorted {
            $0.value.cpu == $1.value.cpu ? $0.key < $1.key : $0.value.cpu > $1.value.cpu
        }.prefix(5).map(app)
        load.topMemory = bundles.filter { $0.value.memory > 0 }.sorted {
            $0.value.memory == $1.value.memory ? $0.key < $1.key : $0.value.memory > $1.value.memory
        }.prefix(5).map(app)
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// The outermost app that contains the program, or the program itself.
    static func app(_ path: String) -> String {
        guard let end = path.range(of: ".app/") else { return path }
        return String(path[..<end.lowerBound]) + ".app"
    }

    static func name(_ path: String) -> String {
        guard path.hasSuffix(".app") else { return (path as NSString).lastPathComponent }
        let shown = FileManager.default.displayName(atPath: path)
        return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
    }
}

/// Compare adapters individually. A new adapter's lifetime bytes must never appear as a burst.
struct NetworkCounters {
    struct Bytes {
        let received: UInt64
        let sent: UInt64
    }

    let moment: TimeInterval
    let adapters: [UInt16: Bytes]

    func rate(since old: Self?) -> SystemLoad.Network? {
        guard let old, moment > old.moment else { return nil }
        var download = 0.0, upload = 0.0
        var measured = false
        for (index, bytes) in adapters {
            guard let before = old.adapters[index],
                  bytes.received >= before.received, bytes.sent >= before.sent else { continue }
            measured = true
            download += Double(bytes.received - before.received)
            upload += Double(bytes.sent - before.sent)
        }
        guard measured else { return nil }
        let elapsed = moment - old.moment
        return .init(download: download / elapsed, upload: upload / elapsed)
    }

    /// Wi-Fi and wired interfaces use enN. Skip bridges, tunnels, loopback and peer-to-peer mirrors.
    static func isPhysical(_ name: String) -> Bool {
        name.hasPrefix("en") && name.count > 2 && name.dropFirst(2).allSatisfy(\.isNumber)
    }

    /// NET_RT_IFLIST2 supplies 64-bit byte counts even on a long-running, busy connection.
    static func read() -> Self? {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return nil }
        var adapters: [UInt16: Bytes] = [:]
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        buffer.withUnsafeBytes { raw in
            // Each routing message starts with a two-byte length, a version and a type.
            var offset = 0
            while size - offset >= 4 {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= size - offset else { break }
                defer { offset += length }
                guard raw[offset + 3] == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size else { continue }
                let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard info.ifm_flags & IFF_UP != 0, info.ifm_flags & IFF_LOOPBACK == 0,
                      if_indextoname(UInt32(info.ifm_index), &name) != nil, isPhysical(String(cString: name)) else { continue }
                adapters[info.ifm_index] = Bytes(received: info.ifm_data.ifi_ibytes, sent: info.ifm_data.ifi_obytes)
            }
        }
        return Self(moment: ProcessInfo.processInfo.systemUptime, adapters: adapters)
    }
}

/// Reads the processor's temperature from the system controller.
final class Thermometer {
    private let controller: Controller
    private let sensors: [Controller.Sensor]

    init?() {
        guard let controller = Controller() else { return nil }
        self.controller = controller
        sensors = controller.processorSensors()
        if sensors.isEmpty { return nil }
    }

    func celsius() -> Double? {
        Self.middle(sensors.compactMap(controller.degrees))
    }

    /// A single sensor jumps by tens of degrees within a second. The middle of all of them is steady.
    static func middle(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    /// Apple silicon answers with a number, Intel with 1/256 of a degree.
    static func degrees(_ value: (type: String, bytes: [UInt8])) -> Double? {
        let result: Double
        switch (value.type, value.bytes.count) {
        case ("flt ", 4): result = Double(value.bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case ("sp78", 2): result = Double(Int16(bitPattern: UInt16(value.bytes[0]) << 8 | UInt16(value.bytes[1]))) / 256
        default: return nil
        }
        // A sleeping core reports zero or nonsense.
        return (5...125).contains(result) ? result : nil
    }

    /// The controller's own protocol: an 80 byte structure in both directions.
    private final class Controller {
        struct Sensor {
            let key: UInt32
            let type: String
            let size: UInt32
        }

        private var port: io_connect_t = 0

        init?() {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return nil }
        }

        deinit { IOServiceClose(port) }

        private func call(_ command: UInt8, key: UInt32 = 0, size: UInt32 = 0, index: UInt32 = 0) -> [UInt8]? {
            var input = [UInt8](repeating: 0, count: 80), output = input, length = 80
            input.withUnsafeMutableBytes {
                $0.storeBytes(of: key, toByteOffset: 0, as: UInt32.self)
                $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
                $0[42] = command
                $0.storeBytes(of: index, toByteOffset: 44, as: UInt32.self)
            }
            let result = IOConnectCallStructMethod(port, 2, input, 80, &output, &length)
            return result == KERN_SUCCESS && output[40] == 0 ? output : nil
        }

        private func number(_ bytes: [UInt8], at offset: Int) -> UInt32 {
            bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        }

        /// The type and the size of a value never change, so this question is asked once.
        private func sensor(_ key: UInt32) -> Sensor? {
            guard let info = call(9, key: key), number(info, at: 28) <= 32 else { return nil }
            return Sensor(key: key, type: Self.text(number(info, at: 32)), size: number(info, at: 28))
        }

        private func read(_ sensor: Sensor) -> [UInt8]? {
            call(5, key: sensor.key, size: sensor.size).map { Array($0[48 ..< 48 + Int(sensor.size)]) }
        }

        func degrees(_ sensor: Sensor) -> Double? {
            read(sensor).flatMap { Thermometer.degrees((sensor.type, $0)) }
        }

        /// Names differ between chips, so on Apple silicon the list comes from the controller.
        func processorSensors() -> [Sensor] {
            func working(_ keys: [UInt32]) -> [Sensor] { keys.compactMap(sensor).filter { degrees($0) != nil } }
            #if arch(arm64)
            guard let count = sensor(Self.code("#KEY")).flatMap(read) else { return [] }
            let total = count.reduce(0) { $0 << 8 | UInt32($1) }
            return working((0 ..< min(total, 6000)).compactMap { call(8, index: $0).map { number($0, at: 0) } }
                .filter { ["Tp", "Te"].contains(Self.text($0).prefix(2)) })
            #else
            let cores = working((0 ..< 10).map { Self.code("TC\($0)C") })
            return cores.isEmpty ? working(["TC0F", "TC0E", "TC0D", "TC0P"].map(Self.code)) : cores
            #endif
        }

        private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
        private static func text(_ code: UInt32) -> String {
            String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
        }
    }
}
