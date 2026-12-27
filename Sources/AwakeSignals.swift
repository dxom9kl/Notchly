import AppKit
import Combine
import Darwin
import IOKit.ps

/// Observes only the selected rules (plus any requested by the open picker).
/// Nothing here takes a power assertion or changes which agents are tracked.
@MainActor
final class AwakeSignals {
    var onChange: ((Set<AwakeReason>, Bool, Int?) -> Void)?

    private var running = false
    private var enabled: Set<AwakeReason> = []
    private var active: Set<AwakeReason> = []
    private var configuring = false
    private var last: Snapshot?
    private struct Snapshot: Equatable {
        let active: Set<AwakeReason>
        let ac: Bool
        let level: Int?
    }

    private var ac = false
    private var level: Int?
    private var battery, screens, agents, studio: AnyCancellable?
    private weak var downloads: Downloads?
    private var progress = AwakeProgress()
    private var agentTimer, downloadTimer: Task<Void,Never>?
    private var downloadExpiry: Date?
    private var probe: Task<Void,Never>?
    private var work = AwakeWorkProbe()
    private var encoding = false
    private var externalConversion = false

    func attach(downloads: Downloads) {
        guard self.downloads !== downloads else { return }
        self.downloads?.onTransfer = nil
        progress = AwakeProgress()
        self.downloads = downloads
        if running && enabled.contains(.download) { followDownloads(true) }
    }

    func start() {
        guard !running else { return }
        running = true
        configuring = true
        // Rules still need power changes when the display is asleep. Skip
        // the visual widget's adapter details and MagSafe registry walk.
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let signals = Unmanaged<AwakeSignals>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { signals.readPower() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            battery = AnyCancellable { CFRunLoopSourceInvalidate(source) }
        }
        readPower()
        let requested = enabled
        enabled.removeAll()
        configuring = false
        if requested.isEmpty { emit() } else { apply(requested) }
    }

    private func readPower() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return }
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String:Any],
                  let state = PowerState.snapshot(battery: values, adapter: nil, magSafe: false) else { continue }
            ac = state.onAC
            level = state.level
            return emit()
        }
        // Desktops have no internal battery.
        level = nil
        ac = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSACPowerValue
        emit()
    }

    func stop() {
        guard running else { return }
        let requested = enabled
        running = false
        battery = nil
        apply([])
        work = AwakeWorkProbe()
        progress = AwakeProgress()
        enabled = requested
        last = nil
    }

    func configure(enabled: Set<AwakeReason>) {
        guard running else { self.enabled = enabled; return }
        apply(enabled)
    }

    private func apply(_ next: Set<AwakeReason>) {
        let changed = next.symmetricDifference(enabled)
        guard !changed.isEmpty else { return }
        configuring = true
        enabled = next
        active.formIntersection(next)
        if changed.contains(.download) { followDownloads(next.contains(.download)) }
        if changed.contains(.agent) {
            agents = nil
            agentTimer?.cancel()
            if next.contains(.agent) {
                agents = AgentActivityMonitor.shared.$snapshot.sink { [weak self] in self?.agentsChanged($0) }
            }
        }
        if changed.contains(.externalDisplay) {
            screens = nil
            if next.contains(.externalDisplay) {
                screens = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
                    .sink { [weak self] _ in self?.checkDisplays() }
                checkDisplays()
            }
        }
        if changed.contains(.conversion) {
            studio = nil
            encoding = false
            externalConversion = false
            if next.contains(.conversion) {
                studio = FilmEncoding.active.sink { [weak self] value in
                    guard let self else { return }
                    self.encoding = value
                    self.set(.conversion, value || self.externalConversion)
                }
            }
        }
        if !changed.isDisjoint(with: [.build, .conversion, .meeting]) { monitorWork() }
        configuring = false
        emit()
    }

    private func emit() {
        guard running, !configuring else { return }
        if enabled.contains(.power) && ac { active.insert(.power) } else { active.remove(.power) }
        let next = Snapshot(active: active, ac: ac, level: level)
        guard last != next else { return }
        last = next
        onChange?(active, ac, level)
    }

    private func set(_ reason: AwakeReason, _ value: Bool) {
        guard enabled.contains(reason), active.contains(reason) != value else { return }
        if value { active.insert(reason) } else { active.remove(reason) }
        emit()
    }

    private func checkDisplays() {
        // The online list includes mirrored monitors, unlike NSScreen.screens.
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        let result = CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count)
        set(.externalDisplay, result == .success && ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 })
    }

    private func agentsChanged(_ update: AgentActivityScan.Update) {
        agentTimer?.cancel()
        if update.sessions.isEmpty {
            // With project details disabled, use only the counts and the
            // monitor's built-in stale-turn timeout. Never enable extra logs.
            let waitingCodex = Set(update.questions.filter { $0.agent == .codex }.map(\.session)).count
            let waitingClaude = Set(update.questions.filter { $0.agent == .claude }.map(\.session)).count
            set(.agent, update.codex > waitingCodex || update.claude > waitingClaude)
            return
        }
        let now = Date()
        let latest = update.sessions.lazy.filter { $0.state == .running && $0.updated <= now + 5 }
            .map(\.updated).max()
        guard let latest, latest + 600 > now else { set(.agent, false); return }
        set(.agent, true)
        agentTimer = expire(.agent, at: latest + 600)
    }

    private func followDownloads(_ enabled: Bool) {
        downloadTimer?.cancel()
        downloadExpiry = nil
        guard enabled else { downloads?.onTransfer = nil; return }
        downloads?.onTransfer = { [weak self] counters in
            guard let self else { return }
            let until = self.progress.update(counters, at: Date())
            self.set(.download, until != nil)
            // Coalesce high-frequency byte updates into one deadline.
            if let current = self.downloadExpiry, let until, until >= current { return }
            self.downloadTimer?.cancel()
            self.downloadExpiry = until
            self.downloadTimer = until.map { self.expire(.download, at: $0) }
        }
    }

    private func expire(_ reason: AwakeReason, at date: Date) -> Task<Void,Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) }
            catch { return }
            guard let self else { return }
            if reason == .download {
                self.downloadExpiry = nil
                if let next = self.progress.expiration(after: Date()) {
                    self.downloadExpiry = next
                    self.downloadTimer = self.expire(.download, at: next)
                    return
                }
            }
            self.set(reason, false)
        }
    }

    private func monitorWork() {
        probe?.cancel()
        let rules = enabled.intersection([.build, .conversion, .meeting])
        guard !rules.isEmpty else { probe = nil; return }
        // The task picker temporarily adds detectors. Keep CPU history when
        // rescheduling, or opening a tab revives every stalled process.
        probe = Task { [weak self, work] in
            while !Task.isCancelled {
                let result = await work.sample(rules)
                guard !Task.isCancelled, self != nil else { return }
                self?.accept(result)
                do { try await Task.sleep(for: .seconds(10), tolerance: .seconds(1)) }
                catch { return }
            }
        }
    }

    private func accept(_ work: Set<AwakeReason>) {
        configuring = true
        externalConversion = work.contains(.conversion)
        set(.conversion, externalConversion || encoding)
        set(.build, work.contains(.build))
        set(.meeting, work.contains(.meeting))
        configuring = false
        emit()
    }
}

/// Only the opt-in CLI and call rules require sampling. No command lines,
/// window titles, audio samples or browser pages are requested.
private actor AwakeWorkProbe {
    private var builds = AwakeProgress()
    private var encoders = AwakeProgress()

    func sample(_ rules: Set<AwakeReason>) -> Set<AwakeReason> {
        var result = Set<AwakeReason>()
        if rules.contains(.meeting) {
            let clients = AudioOutputs.clients(onlyRunning: true)
            let inputs = Set(clients.filter(\.recording).map { AudioOutputs.normalize($0.bundle) })
            let outputs = Set(clients.filter(\.active).map { AudioOutputs.normalize($0.bundle) })
            if AwakeDetection.meeting(inputs: inputs, outputs: outputs) { result.insert(.meeting) }
        }
        guard rules.contains(.build) || rules.contains(.conversion) else { return result }
        var pids = [pid_t](repeating: 0, count: 4096)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let length = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, bytes)
        guard length > 0 else { return result }
        var names = [CChar](repeating: 0, count: 64)
        var compiling = [Int:Int64](), converting = [Int:Int64]()
        for pid in pids.prefix(Int(length) / MemoryLayout<pid_t>.stride) where pid > 1 {
            guard proc_name(pid, &names, UInt32(names.count)) > 0,
                  let kind = AwakeDetection.work(String(cString: names)),
                  rules.contains(kind == .build ? .build : .conversion) else { continue }
            var task = proc_taskinfo()
            let size = Int32(MemoryLayout.size(ofValue: task))
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else { continue }
            let cpu = Int64(clamping: task.pti_total_user + task.pti_total_system)
            if kind == .build { compiling[Int(pid)] = cpu }
            else { converting[Int(pid)] = cpu }
        }
        let now = Date()
        if builds.update(rules.contains(.build) ? compiling : nil, at: now) != nil { result.insert(.build) }
        if encoders.update(rules.contains(.conversion) ? converting : nil, at: now) != nil { result.insert(.conversion) }
        return result
    }
}
