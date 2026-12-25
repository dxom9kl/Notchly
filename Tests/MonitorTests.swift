import Foundation

@main
@MainActor
struct MonitorTests {
    static func main() {
        countsTicks()
        readsTemperature()
        namesApps()
        looksOnlyWhenNeeded()
        sharedReadings()
        looksAtThisMac()
        print("PASS — processor share, temperature, app names, pauses of the monitor and a look at this Mac")
    }

    @discardableResult
    static func wait(_ seconds: Double = 10, until done: () -> Bool = { false }) -> Bool {
        let end = Date() + seconds
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date() + 0.005)
        }
        return done()
    }

    static func countsTicks() {
        let old = Ticks(busy: 1000, idle: 3000)
        precondition(Ticks(busy: 1030, idle: 3070).share(since: old) == 0.3)
        precondition(old.share(since: old) == 0)
        // The kernel's counters start again from zero.
        precondition(Ticks(busy: 24, idle: 3025).share(since: Ticks(busy: .max, idle: 3000)) == 0.5)
    }

    static func readsTemperature() {
        func bytes(_ value: Float) -> [UInt8] { withUnsafeBytes(of: value) { Array($0) } }
        precondition(Thermometer.degrees(("flt ", bytes(48.5))) == 48.5)
        precondition(Thermometer.degrees(("sp78", [0x30, 0x80])) == 48.5)
        // A sleeping core, nonsense and formats that aren't a temperature.
        let useless: [(String, [UInt8])] = [("flt ", bytes(0)), ("flt ", bytes(.nan)), ("flt ", bytes(4000)), ("flt ", []),
                                            ("sp78", [0xFF, 0]), ("sp78", [0x30]), ("ui8 ", [48])]
        for value in useless { precondition(Thermometer.degrees(value) == nil) }
        precondition(Thermometer.middle([]) == nil)
        precondition(Thermometer.middle([97, 41, 44, 43, 0]) == 43)
    }

    static func namesApps() {
        let helper = "/Applications/Some Browser.app/Contents/Frameworks/Some Helper.app/Contents/MacOS/Some Helper"
        precondition(ProcessTimes.app(helper) == "/Applications/Some Browser.app")
        precondition(ProcessTimes.name(ProcessTimes.app(helper)) == "Some Browser")
        precondition(ProcessTimes.name(ProcessTimes.app("/usr/bin/yes")) == "yes")
    }

    private final class Looks: @unchecked Sendable {
        private let lock = NSLock()
        private var kinds: [Bool] = []
        var all: [Bool] { lock.withLock { kinds } }
        func add(_ withApps: Bool) -> SystemLoad {
            lock.withLock {
                kinds.append(withApps)
                return SystemLoad(processor: Double(kinds.count))
            }
        }
    }

    static func looksOnlyWhenNeeded() {
        let looks = Looks()
        let monitor = SystemMonitor(measure: { withApps in
            let sample = looks.add(withApps)
            await Task.yield()
            return sample
        }, pace: 0.01)
        wait(0.1)
        precondition(looks.all.isEmpty && monitor.load == nil)

        // The page also shows the busiest app. The history has room for the last looks only.
        monitor.onPage = true
        precondition(wait { looks.all.count > SystemMonitor.samples + 3 && monitor.load?.processor == Double(looks.all.count) })
        precondition(monitor.history.count == SystemMonitor.samples && monitor.history.last == monitor.load)
        precondition(looks.all.allSatisfy { $0 })

        // Closing the page leaves the numbers in the menu bar, and the line goes on.
        monitor.inMenuBar = true
        monitor.onPage = false
        precondition(!monitor.history.isEmpty)
        let before = looks.all.count
        precondition(wait { looks.all.count > before + 3 } && looks.all.last == false)

        // Nobody looks at the numbers any more.
        monitor.inMenuBar = false
        wait(0.05)
        let end = looks.all.count
        wait(0.2)
        precondition(looks.all.count == end)
        // After the pause the line starts again, and until then the old one stays.
        let old = monitor.history
        monitor.onPage = true
        precondition(old.count > 3 && monitor.history == old)
        // The sampler records a request before the main actor publishes its result.
        // Wait for that result, then verify the resumed history contains only new data.
        precondition(wait { (monitor.load?.processor ?? 0) > Double(end) })
        precondition(looks.all.count > end && monitor.history.count < old.count)
        precondition(monitor.history.first?.processor == Double(end+1) && monitor.history.last == monitor.load)
        monitor.onPage = false
    }

    /// Hold a measurement in flight until the test explicitly delivers it.
    /// The main actor can now suspend the monitor at a known point in a sample.
    @MainActor private final class Probe {
        private(set) var requests = [Bool]()
        private var reply: CheckedContinuation<SystemLoad, Never>?
        var pending: Bool { reply != nil }

        func measure(_ withApps: Bool) async -> SystemLoad {
            precondition(!pending)
            requests.append(withApps)
            return await withCheckedContinuation { reply = $0 }
        }

        func deliver() {
            guard let reply else { preconditionFailure("Missing monitor request") }
            self.reply = nil
            reply.resume(returning: SystemLoad(processor: Double(requests.count)))
        }
    }

    static func sharedReadings() {
        let probe = Probe()
        let monitor = SystemMonitor(measure:{ await probe.measure($0) },pace:0.01)
        precondition(monitor.active == nil)
        monitor.inDock = true
        monitor.dockInterval = 10
        precondition(monitor.active?.period == 10)
        monitor.inMenuBar = true
        precondition(monitor.active?.period == 3)
        monitor.onPage = true
        precondition(monitor.active == .init(period:1.5,includeApps:true))
        monitor.dockInterval = 1
        precondition(monitor.active == .init(period:1,includeApps:true))
        for number in 1...6 {
            precondition(wait { probe.pending })
            precondition(probe.requests.count == number && probe.requests.last == true)
            probe.deliver()
            precondition(wait { monitor.load?.processor == Double(number) })
        }
        precondition(wait { probe.pending })
        let mark = probe.requests.count
        let previous = monitor.history
        for _ in 0..<200 { monitor.inMenuBar = false;monitor.inMenuBar = true }
        precondition(monitor.active == .init(period:1,includeApps:true))
        monitor.suspended = true
        precondition(monitor.active == nil)
        probe.deliver()
        wait(0.1)
        precondition(probe.requests.count == mark && !probe.pending)
        precondition(monitor.history == previous && monitor.load == previous.last)
        monitor.dockInterval = 8
        monitor.onPage = false
        monitor.inMenuBar = false
        precondition(monitor.active == nil)
        monitor.suspended = false
        precondition(monitor.active == .init(period:8,includeApps:false))
        precondition(wait { probe.pending })
        precondition(probe.requests.count == mark+1 && probe.requests.last == false)
        probe.deliver()
        precondition(wait { monitor.load?.processor == Double(mark+1) && monitor.history.count == 1 })
        precondition(wait { probe.pending })
        let after = probe.requests.count
        monitor.inDock = false
        probe.deliver()
        wait(0.16)
        precondition(monitor.active == nil && after == probe.requests.count && !probe.pending)
        precondition(monitor.load?.processor == Double(mark+1) && monitor.history.count == 1)
    }

    static func looksAtThisMac() {
        let monitor = SystemMonitor()
        monitor.onPage = true
        guard wait(until: { monitor.load != nil }), let load = monitor.load else { fatalError("The monitor has no numbers") }
        monitor.onPage = false
        precondition((0...1).contains(load.processor) && load.memory > 0 && load.memory <= 1 && load.usedMemory > 100_000_000)
        // Virtual Macs have no thermometer.
        precondition(load.temperature == nil || (5...125).contains(load.temperature!))
        precondition(load.busiest.map { !$0.name.isEmpty && (0...1).contains($0.processor) } ?? true)
    }
}
