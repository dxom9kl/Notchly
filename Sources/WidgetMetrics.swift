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
    private var fastTask:Task<Void,Never>?
    private var diskTask:Task<Void,Never>?
    private var visible = Set<DockWidget>()
    private var seconds = 0.0

    func use(_ widgets:Set<DockWidget>,pace:Double,volumes:Set<String> = [],all:Bool = false) {
        let needed = widgets.intersection([.network,.disk,.rings])
        guard live,needed != visible || pace != seconds || selected != volumes || all != details else { return }
        let fastChanged = needed.subtracting([.disk]) != visible.subtracting([.disk]) || pace != seconds
        let diskChanged = needed.contains(.disk) != visible.contains(.disk) || selected != volumes || all != details
        visible = needed;seconds = pace
        selected = volumes;details = all
        if !needed.contains(.network), network != nil { network = nil }
        if !needed.contains(.rings), gpu != nil { gpu = nil }
        if !needed.contains(.disk) {
            observing = nil
            if !self.volumes.isEmpty { self.volumes = [] }
        } else if observing == nil {
            let center = NSWorkspace.shared.notificationCenter
            observing = Publishers.MergeMany([NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification,
                NSWorkspace.didRenameVolumeNotification].map { center.publisher(for:$0) })
                .debounce(for:.milliseconds(240),scheduler:DispatchQueue.main)
                .sink { [weak self] _ in self?.restartDisks() }
        }
        if diskChanged { restartDisks() }
        if fastChanged { restartFast() }
    }

    // A slow volume or a mount notification must not interrupt traffic deltas.
    private func restartDisks() {
        diskTask?.cancel()
        diskTask = nil
        guard visible.contains(.disk) else { return }
        let ids = selected, all = details
        diskTask = Task { [weak self] in
            while !Task.isCancelled {
                let disks = await Task.detached(priority:.utility) {
                    MeterVolume.read(selected:ids,all:all)
                }.value
                guard self != nil,!Task.isCancelled else { return }
                if self?.volumes != disks { self?.volumes = disks }
                do { try await Task.sleep(for:.seconds(30),tolerance:.milliseconds(300)) } catch { return }
            }
        }
    }

    private func restartFast() {
        fastTask?.cancel()
        fastTask = nil
        let traffic = visible.contains(.network), graphics = visible.contains(.rings), pace = max(1,seconds)
        guard traffic || graphics else { return }
        fastTask = Task { [weak self] in
            var previous = [String:InterfaceBytes](), then = 0.0
            while !Task.isCancelled {
                let (bytes,now,load) = await Task.detached(priority:.utility) {
                    let bytes = traffic ? InterfaceBytes.read():[:]
                    let now = ProcessInfo.processInfo.systemUptime
                    return (bytes,now,graphics ? DockStorage.gpu():nil)
                }.value
                guard self != nil,!Task.isCancelled else { return }
                if self?.gpu != load { self?.gpu = load }
                if traffic {
                    if then > 0 {
                        let next = InterfaceBytes.rate(from:previous,to:bytes,seconds:now-then)
                        if self?.network != next { self?.network = next }
                    }
                    previous = bytes; then = now
                }
                do { try await Task.sleep(for:.seconds(pace),tolerance:.milliseconds(300)) } catch { return }
            }
        }
    }
    deinit { fastTask?.cancel(); diskTask?.cancel() }
}
