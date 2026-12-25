import Foundation
import CoreAudio

/// A running fader only follows the specific set of output IDs and process
/// lifetimes approved by the user. A replacement PID or a route change
/// invalidates the fader, even for the same bundle.
struct MixerPlan:Equatable,Sendable {
    struct Process:Hashable,Sendable {
        let object:AudioObjectID
        let pid:Int32
        let client:String
    }
    struct Device:Equatable,Sendable {
        let object:AudioObjectID
        let uid:String
        let rate:Double
        let channels:UInt32
        let transport:UInt32
        let inputStreams:Int
        var supported:Bool {
            guard object != kAudioObjectUnknown,!uid.isEmpty,rate.isFinite,
                  (8000...192000).contains(rate),channels == 2,inputStreams == 0 else { return false }
            switch transport {
            case kAudioDeviceTransportTypeAirPlay,kAudioDeviceTransportTypeVirtual,kAudioDeviceTransportTypeAggregate:
                return false
            default:return true
            }
        }
    }
    let device:Device
    let processes:Set<Process>
    var valid:Bool {
        device.supported && !processes.isEmpty && processes.count <= 32 &&
        processes.allSatisfy { $0.pid > 0 && $0.pid != getpid() && $0.object != 0 && !$0.client.isEmpty }
    }

    func continues(on other:MixerPlan?) -> Bool { valid && other == self }

    struct Health {
        private let start:TimeInterval
        private var since:TimeInterval
        private var count:UInt32 = 0
        init(start:TimeInterval) { self.start = start;since = start }
        mutating func accepts(blocks:UInt32,error:Bool,hasSignal:Bool = true,at now:TimeInterval) -> Bool {
            // A denied output tap can receive empty PCM at a normal cadence.
            // Once a real sample has arrived, quiet passages are legitimate.
            guard !error,hasSignal || now-start < 2.5 else { return false }
            if count != blocks { count = blocks;since = now;return true }
            return now-since < (count == 0 ? 1.5:2.5)
        }
    }
}
