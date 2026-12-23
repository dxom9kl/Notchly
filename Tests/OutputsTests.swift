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

        // Macs without speakers, like the ones that run these tests online, can have an empty list.
        let list = SoundDevice.outputs(laptop: true)
        precondition(Set(list.map(\.id)).count == list.count && list.allSatisfy { !$0.name.isEmpty && !$0.symbol.isEmpty })
        if let now = SoundDevice.current(), !list.isEmpty { precondition(list.contains { $0.id == now }) }
        print("PASS — pictures of the devices, the devices of this Mac")
    }
}
