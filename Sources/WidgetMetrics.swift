import AppKit
import Combine
import Darwin
import IOKit

enum DockStorage {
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
    @Published private(set) var volumes:[MeterVolume] = []
    private var selected = Set<String>()
    private var observing:AnyCancellable?
    private var details = false
    private let live:Bool
    init(live:Bool = true) { self.live = live }
    func preview(volumes:[MeterVolume],network:InterfaceBytes.Rate?,gpu:Double?) {
        guard !live else { return }
        self.volumes = volumes
        self.network = network
        self.gpu = gpu
    }
    @Published private(set) var gpu:Double?
    private var task:Task<Void,Never>?
    private var visible = Set<DockWidget>()
    private var seconds = 0.0

    func use(_ widgets:Set<DockWidget>,pace:Double,volumes:Set<String> = [],all:Bool = false) {
        let needed = widgets.intersection([.network,.disk,.rings])
        guard live,needed != visible || pace != seconds || selected != volumes || all != details else { return }
        visible = needed;seconds = pace
        selected = volumes;details = all
        if !needed.contains(.network) { network = nil }
        if !needed.contains(.rings) { gpu = nil }
        if !needed.contains(.disk) {
            observing = nil
            if !self.volumes.isEmpty { self.volumes = [] }
        } else if observing == nil {
            let center = NSWorkspace.shared.notificationCenter
            observing = Publishers.MergeMany([NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification,
                NSWorkspace.didRenameVolumeNotification].map { center.publisher(for:$0) })
                .debounce(for:.milliseconds(240),scheduler:DispatchQueue.main)
                .sink { [weak self] _ in self?.restart() }
        }
        restart()
    }
    private func restart() {
        task?.cancel()
        task = nil
        let needed = visible,ids = selected,all = details,pace = seconds
        if network != nil { network = nil }
        guard !needed.isEmpty else { return }
        let fast = !needed.isDisjoint(with:[.network,.rings])
        task = Task { [weak self] in
            var previous = [String:InterfaceBytes](),then = 0.0,coarse = -60.0
            while !Task.isCancelled {
                let refreshDisks = needed.contains(.disk) && ProcessInfo.processInfo.systemUptime-coarse >= 29.5
                let values = await Task.detached(priority:.utility) {
                    let bytes = needed.contains(.network) ? InterfaceBytes.read():[:]
                    let now = ProcessInfo.processInfo.systemUptime
                    let graphics = needed.contains(.rings) ? DockStorage.gpu():nil
                    let disk = refreshDisks ? MeterVolume.read(selected:ids,all:all):[]
                    return (bytes,disk,graphics,now)
                }.value
                guard self != nil,!Task.isCancelled else { return }
                let now = values.3
                if refreshDisks {
                    coarse = now
                    if self?.volumes != values.1 { self?.volumes = values.1 }
                }
                if self?.gpu != values.2 { self?.gpu = values.2 }
                let next = InterfaceBytes.rate(from:previous,to:values.0,seconds:now-then)
                if self?.network != next { self?.network = next }
                previous = values.0;then = now
                do { try await Task.sleep(for:.seconds(fast ? max(1,pace):30),tolerance:.milliseconds(300)) } catch { return }
            }
        }
    }
    deinit { task?.cancel() }
}
