import AppKit
import CoreAudio

/// Core Audio reports output start/stop and process churn without tapping the audio stream.
/// The serial queue owns every registration, including removal on shutdown.
final class PlaybackSignals {
    private let queue = DispatchQueue(label: "Notchly.output-changes", qos: .userInitiated)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var clients: [AudioObjectID: [AudioObjectPropertySelector]] = [:]
    private var pending = false
    private var dirty = false
    private var stopped = false
    private let notify: () -> Void
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.schedule() }
    private lazy var changedClients: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.dirty = true
        self?.schedule()
    }

    init(_ notify: @escaping () -> Void) {
        self.notify = notify
        queue.async { [self] in
            var list = Self.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectAddPropertyListenerBlock(system, &list, queue, changedClients)
            observeClients()
            schedule()
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func observeClients() {
        guard !stopped else { return }
        let latest = Set(AudioOutputs.objects(kAudioHardwarePropertyProcessObjectList))
        let existing = Set(clients.keys)
        for id in existing.subtracting(latest) { removeClient(id) }
        for id in latest.subtracting(existing) {
            // Some devices accept the output-only listener yet only signal the aggregate
            // running property. Read actual input/output flags on either notification.
            for selector in [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput] {
                var property = Self.address(selector)
                if AudioObjectAddPropertyListenerBlock(id, &property, queue, changed) == noErr {
                    clients[id, default: []].append(selector)
                }
            }
        }
    }

    private func removeClient(_ id: AudioObjectID) {
        for selector in clients.removeValue(forKey: id) ?? [] {
            var property = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(id, &property, queue, changed)
        }
    }

    private func schedule() {
        guard !pending, !stopped else { return }
        pending = true
        queue.asyncAfter(deadline: .now() + .milliseconds(18)) { [weak self] in
            guard let self, !self.stopped else { return }
            self.pending = false
            if self.dirty { self.dirty = false; self.observeClients() }
            self.notify()
        }
    }

    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            var list = Self.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectRemovePropertyListenerBlock(system, &list, queue, changedClients)
            for id in Array(clients.keys) { removeClient(id) }
        }
    }
}
