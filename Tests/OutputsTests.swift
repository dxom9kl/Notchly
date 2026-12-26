import CoreAudio
import Foundation

/// Pictures of the devices and a look at the ones of this Mac. The sound stays where it is.
@main
struct OutputsTests {
    static func main() {
        func symbol(_ transport: UInt32, source: UInt32 = 0, _ airpods: AirPodsModel? = nil, laptop: Bool = true) -> String {
            SoundDevice.symbol(transport: transport, source: source, airpods: airpods, laptop: laptop)
        }
        precondition(symbol(kAudioDeviceTransportTypeBuiltIn) == "laptopcomputer" && symbol(kAudioDeviceTransportTypeBuiltIn, laptop: false) == "desktopcomputer")
        precondition(symbol(kAudioDeviceTransportTypeBuiltIn, source: 0x6864_706E) == "headphones")
        precondition(symbol(kAudioDeviceTransportTypeBluetooth, .pro) == "airpodspro" && symbol(kAudioDeviceTransportTypeBluetooth, .max) == "airpodsmax" && symbol(kAudioDeviceTransportTypeBluetooth) == "headphones")
        precondition(symbol(kAudioDeviceTransportTypeHDMI) == "display" && symbol(kAudioDeviceTransportTypeUSB) == "hifispeaker.fill" && symbol(kAudioDeviceTransportTypeAirPlay) == "airplayaudio")
        precondition(symbol(kAudioDeviceTransportTypeVirtual) == "waveform" && symbol(0) == "hifispeaker.fill")

        let old = SoundOutputs.Device(id:10,name:"Display",symbol:"display",uid:"one")
        let other = SoundOutputs.Device(id:10,name:"Display",symbol:"display",uid:"two")
        let returned = SoundOutputs.Device(id:12,name:"Display",symbol:"display",uid:"one")
        precondition(old.resolved(in:[other]) == nil && old.resolved(in:[]) == nil)
        precondition(old.resolved(in:[other,returned]) == 12)
        // Macs without speakers, like the ones that run these tests online, can have an empty list.
        let list = SoundDevice.outputs(laptop: true)
        precondition(Set(list.map(\.id)).count == list.count && list.allSatisfy { !$0.name.isEmpty && !$0.symbol.isEmpty })
        if let now = SoundDevice.current(), !list.isEmpty { precondition(list.contains { $0.id == now }) }
        // An unattached CoreSpeech stream can coexist with active speakers.
        // Never accept a busy microphone, missing input or unreadable flag.
        precondition(MenuDevices.isUnattachedSpeech(bytes: 0, bundle: "com.apple.CoreSpeech"))
        precondition(!MenuDevices.isUnattachedSpeech(bytes: 4, bundle: "com.apple.CoreSpeech"))
        precondition(!MenuDevices.isUnattachedSpeech(bytes: nil, bundle: "com.apple.CoreSpeech"))
        precondition(!MenuDevices.isUnattachedSpeech(bytes: 0, bundle: nil))
        precondition(!MenuDevices.isUnattachedSpeech(bytes: 0, bundle: "org.example.recorder"))
        func idle(_ sizes: [UInt32?], _ active: [Bool?]) -> Bool {
            MenuDevices.inputsIdle(sizes.indices.map(UInt32.init), streams: { sizes[Int($0)] }, running: { active[Int($0)] })
        }
        precondition(idle([0, 4], [true, false]))
        precondition(!idle([4, 4, 0], [false, true, false]))
        precondition(!idle([4], [nil]) && !idle([4, nil], [false, false]))
        precondition(!idle([0], [false]) && !idle([], []))
        func activity(_ counts: [UInt32?], _ clients: [Bool?], speech: Bool = true,
                      devicesIdle: Bool = true) -> MenuDevices.Activity {
            MenuDevices.inputActivity(clients.indices.map(UInt32.init), running: { clients[Int($0)] },
                attached: { counts[Int($0)] }, bundle: { _ in speech ? "com.apple.CoreSpeech" : "com.example.call" },
                idle: { devicesIdle })
        }
        precondition(activity([], []) == .unknown)
        precondition(activity([nil], [false]) == .idle)
        precondition(activity([0], [true]) == .idle)
        precondition(activity([0], [true], devicesIdle: false) == .unknown)
        precondition(activity([0], [true], speech: false) == .unknown)
        precondition(activity([1], [true], speech: false) == .unknown)
        precondition(activity([4], [true], speech: false) == .microphone)
        precondition(activity([0, 4], [true, true], devicesIdle: false) == .microphone)
        precondition(activity([4, 0], [true, true], devicesIdle: false) == .microphone)
        precondition(activity([4, nil], [true, true]) == .unknown)
        precondition(activity([4, 4], [true, nil]) == .unknown)
        for input in [MenuDevices.Activity.idle, .unknown, .microphone] {
            precondition(MenuDevices.activity(camera: true, input: input) == .camera)
            precondition(MenuDevices.activity(camera: nil, input: input) == .unknown)
            precondition(MenuDevices.activity(camera: false, input: input) == input)
        }
        // Only the process list may be shared across polls, and only as long
        // as a working listener and live input flags confirm the same call.
        var inventory = MenuDevices.InputInventory()
        let start = ContinuousClock.now
        var reads = 0, samples = 0
        func poll(_ rev: UInt64?, _ value: MenuDevices.Activity, _ after: Int = 0) -> MenuDevices.Activity {
            inventory.read(revision: rev, now: start + .seconds(after),
                clients: { reads += 1; return [1] },
                sample: { ids in precondition(ids == [1]); samples += 1; return value })
        }
        precondition(poll(1, .microphone) == .microphone)
        precondition(poll(1, .microphone) == .microphone && reads == 1 && samples == 2)
        precondition(poll(2, .microphone) == .microphone && reads == 2)
        precondition(poll(2, .microphone, 3) == .microphone && reads == 3)
        precondition(poll(2, .unknown, 3) == .unknown)
        precondition(poll(2, .microphone, 3) == .microphone && reads == 4)
        precondition(poll(2, .idle, 3) == .idle && reads == 5)
        precondition(poll(nil, .microphone, 4) == .microphone)
        precondition(poll(nil, .microphone, 4) == .microphone && reads == 7)
        print("PASS — devices of this Mac, microphone activity and idle input verification")
    }
}
