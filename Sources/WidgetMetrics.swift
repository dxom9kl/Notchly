import Foundation
import Darwin
import IOKit

struct InterfaceBytes: Sendable, Equatable {
    var received:UInt32
    var sent:UInt32
    static func read() -> [String:Self] {
        var head:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [:] }
        defer { freeifaddrs(head) }
        var interfaces = [String:Self]()
        var current = head
        while let ptr = current {
            let entry = ptr.pointee
            current = entry.ifa_next
            guard let addr = entry.ifa_addr, Int32(addr.pointee.sa_family) == AF_LINK,
                  (Int32(entry.ifa_flags) & IFF_UP) != 0, let counters = entry.ifa_data else { continue }
            let name = String(cString:entry.ifa_name)
            // Physical interfaces only. The same packet can appear on utun and en0.
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("ppp") else { continue }
            let stats = counters.assumingMemoryBound(to:if_data.self).pointee
            interfaces[name] = .init(received:stats.ifi_ibytes,sent:stats.ifi_obytes)
        }
        return interfaces
    }
    struct Rate: Equatable,Sendable { let down,up:Double }
    static func rate(from old:[String:Self],to next:[String:Self],seconds:Double) -> Rate? {
        guard seconds > 0.05,seconds < 120 else { return nil }
        var rx = 0.0,tx = 0.0,available = false
        func delta(_ v:UInt32,_ last:UInt32) -> Double {
            if v < last && last < 0xc0000000 { return 0 }
            return Double(v &- last)/seconds
        }
        for (name,counts) in next {
            guard let before = old[name] else { continue }
            available = true
            rx += delta(counts.received,before.received)
            tx += delta(counts.sent,before.sent)
        }
        return available ? Rate(down:rx,up:tx):nil
    }
}

struct DockStorage: Equatable,Sendable {
    let total,free: Int64
    var share: Double { total > 0 ? min(1,max(0,1-Double(free)/Double(total))):0 }
    static func read() -> Self? {
        let volume = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? volume.resourceValues(forKeys:[.volumeTotalCapacityKey,.volumeAvailableCapacityForImportantUsageKey,.volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init) else { return nil }
        return .init(total:Int64(total),free:free)
    }
    static func gpu() -> Double? {
        var services:io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOAccelerator"),&services) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(services) }
        var load:Double?
        while true {
            let entry = IOIteratorNext(services)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            guard let stats = IORegistryEntryCreateCFProperty(entry,"PerformanceStatistics" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? [String:Any],
                  let value = (stats["Device Utilization %"] as? NSNumber)?.doubleValue,value.isFinite else { continue }
            load = max(load ?? 0,min(1,max(0,value/100)))
        }
        return load
    }
}

@MainActor
final class WidgetMetrics: ObservableObject {
    @Published private(set) var network:InterfaceBytes.Rate?
    @Published private(set) var storage:DockStorage?
    @Published private(set) var gpu:Double?
    @Published private(set) var battery:PowerState?
    private var task:Task<Void,Never>?
    private var visible = Set<DockWidget>()
    private var seconds = 0.0

    func use(_ widgets:Set<DockWidget>,pace:Double) {
        let needed = widgets.intersection([.network,.disk,.battery,.rings])
        guard needed != visible || pace != seconds else { return }
        visible = needed; seconds = pace
        task?.cancel()
        guard !needed.isEmpty else { return }
        let fast = !needed.isDisjoint(with:[.network,.rings])
        task = Task { [weak self] in
            var previous = [String:InterfaceBytes](),then = 0.0,coarse = -60.0
            while !Task.isCancelled {
                let now = ProcessInfo.processInfo.systemUptime, all = now-coarse >= 30
                let values = await Task.detached(priority:.utility) {
                    let bytes = needed.contains(.network) ? InterfaceBytes.read():[:]
                    let disk = all && needed.contains(.disk) ? DockStorage.read():nil
                    let graphics = needed.contains(.rings) ? DockStorage.gpu():nil
                    let power = all && needed.contains(.battery) ? PowerSystem.read():nil
                    return (bytes,disk,graphics,power)
                }.value
                guard self != nil,!Task.isCancelled else { return }
                if all {
                    coarse = now
                    if self?.storage != values.1 { self?.storage = values.1 }
                    if self?.battery != values.3 { self?.battery = values.3 }
                }
                if self?.gpu != values.2 { self?.gpu = values.2 }
                let next = InterfaceBytes.rate(from:previous,to:values.0,seconds:now-then)
                if self?.network != next { self?.network = next }
                previous = values.0; then = now
                do { try await Task.sleep(for:.seconds(fast ? max(1,pace):30),tolerance:.milliseconds(300)) } catch { return }
            }
        }
    }
}
