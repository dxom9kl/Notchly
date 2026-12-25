import CoreAudio
import Foundation
import NotchlyFader

enum MixerError:Error,Equatable {
    case unavailable, unsupported, changed, access, failed
}

/// Queries are off the main thread. Reading the output list never creates
/// a tap. Only an explicit request for one of these plans reaches start().
enum MixerHardware {
    static func address(_ selector:UInt32,_ scope:UInt32 = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:kAudioObjectPropertyElementMain)
    }
    static func word(_ id:AudioObjectID,_ selector:UInt32) -> UInt32? {
        var property = address(selector)
        var n:UInt32 = 4,value:UInt32 = 0
        guard AudioObjectGetPropertyData(id,&property,0,nil,&n,&value) == noErr,n == 4 else { return nil }
        return value
    }
    static func streams(_ device:AudioObjectID,_ scope:UInt32,_ selector:UInt32 = kAudioDevicePropertyStreams) -> [AudioObjectID]? {
        var property = address(selector,scope)
        var n:UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device,&property,0,nil,&n) == noErr,n%4 == 0,n <= 128 else { return nil }
        if n == 0 { return [] }
        var objects = [AudioObjectID](repeating:0,count:Int(n/4))
        guard AudioObjectGetPropertyData(device,&property,0,nil,&n,&objects) == noErr else { return nil }
        return Array(objects.prefix(Int(n/4)))
    }
    static func format(_ stream:AudioObjectID,_ selector:UInt32 = kAudioStreamPropertyVirtualFormat) -> AudioStreamBasicDescription? {
        var property = address(selector)
        var format = AudioStreamBasicDescription()
        var n = UInt32(MemoryLayout.size(ofValue:format))
        guard AudioObjectGetPropertyData(stream,&property,0,nil,&n,&format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mChannelsPerFrame == 2,format.mBytesPerFrame == (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 ? 8:4) else { return nil }
        return format
    }
    static func uid(_ id:AudioObjectID) -> String? {
        var property = address(kAudioDevicePropertyDeviceUID)
        var string:Unmanaged<CFString>?
        var n = UInt32(MemoryLayout.size(ofValue:string))
        guard AudioObjectGetPropertyData(id,&property,0,nil,&n,&string) == noErr else { return nil }
        return string?.takeRetainedValue() as String?
    }
    static func current() -> MixerPlan.Device? {
        guard let id = word(AudioObjectID(kAudioObjectSystemObject),kAudioHardwarePropertyDefaultOutputDevice),id != 0,
              let uid = uid(id),let transport = word(id,kAudioDevicePropertyTransportType),
              let outputs = streams(id,kAudioObjectPropertyScopeOutput),outputs.count == 1,
              let inputs = streams(id,kAudioObjectPropertyScopeInput),let format = format(outputs[0]) else { return nil }
        return .init(object:id,uid:uid,rate:format.mSampleRate,channels:format.mChannelsPerFrame,
                     transport:transport,inputStreams:inputs.count)
    }
    static func paths() -> [String:MixerPlan]? {
        guard #available(macOS 14.2,*),let device = current(),device.supported else { return nil }
        let clients = AudioOutputs.clients().filter { client in
            guard client.active,!client.bundle.isEmpty,
                  let devices = streams(client.object,kAudioObjectPropertyScopeOutput,kAudioProcessPropertyDevices)
                  else { return false }
            return devices.contains(device.object)
        }
        let data = Dictionary(grouping:clients,by:\.bundle)
        return data.mapValues { members in
            let processes = Set(members.map { MixerPlan.Process(object:$0.object,pid:$0.pid,client:$0.bundle) })
            return .init(device:device,processes:processes)
        }.filter { $0.value.valid }
    }
    static func supports(_ aggregate:AudioObjectID,_ scope:UInt32,rate:Double) -> Bool {
        guard let items = streams(aggregate,scope),items.count == 1,let info = format(items[0]) else { return false }
        return info.mSampleRate == rate
    }
}

final class MixerRoute {
    let plan:MixerPlan
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var io:AudioDeviceIOProcID?
    private var state:UnsafeMutablePointer<NTFader>?
    private var health = MixerPlan.Health(start:ProcessInfo.processInfo.systemUptime)
    private(set) var level:Int
    init(plan:MixerPlan,level:Int) {
        self.plan = plan
        self.level = max(0,min(100,level))
    }
    @available(macOS 14.2,*)
    func start() throws {
        guard plan.valid,let name = plan.processes.first?.client,
              plan.processes.allSatisfy({ $0.client == name }),
              plan.continues(on:MixerHardware.paths()?[name]) else { throw MixerError.changed }
        let ids = plan.processes.map(\.object).sorted()
        let device = plan.device
        let info = CATapDescription(processes:ids,deviceUID:device.uid,stream:0)
        info.name = "Notchly"
        info.isPrivate = true
        info.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(info,&tap) == noErr,tap != 0 else { throw MixerError.access }
        do {
            guard let stream = MixerHardware.format(tap,kAudioTapPropertyFormat),
                  stream.mSampleRate == device.rate else { throw MixerError.unsupported }
            let config:[String:Any] = [
                kAudioAggregateDeviceNameKey:"Notchly · \(name)",
                kAudioAggregateDeviceUIDKey:"ua.obriy.notch.mix."+UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey:1,
                kAudioAggregateDeviceIsStackedKey:0,
                kAudioAggregateDeviceMainSubDeviceKey:device.uid,
                kAudioAggregateDeviceSubDeviceListKey:[[kAudioSubDeviceUIDKey:device.uid]],
                kAudioAggregateDeviceTapAutoStartKey:0,
                kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:info.uuid.uuidString,kAudioSubTapDriftCompensationKey:1]]
            ]
            guard AudioHardwareCreateAggregateDevice(config as CFDictionary,&aggregate) == noErr,aggregate != 0 else { throw MixerError.failed }
            guard MixerHardware.supports(aggregate,kAudioObjectPropertyScopeInput,rate:device.rate),
                  MixerHardware.supports(aggregate,kAudioObjectPropertyScopeOutput,rate:device.rate) else { throw MixerError.unsupported }
            guard plan.continues(on:MixerHardware.paths()?[name]) else { throw MixerError.changed }
            guard let context = NTCreateLevel(UInt32(level)) else { throw MixerError.failed }
            state = context
            guard NTRegisterFader(aggregate,context,&io) == noErr,let io,
                  AudioDeviceStart(aggregate,io) == noErr else { throw MixerError.access }
            health = .init(start:ProcessInfo.processInfo.systemUptime)
        } catch { stop();throw error }
    }
    func set(_ percent:Int) {
        guard let state else { return }
        level = min(100,max(0,percent))
        NTSetLevel(state,UInt32(level))
    }
    func running() -> Bool {
        guard let state else { return false }
        return health.accepts(blocks:NTBlocks(state),error:NTFailed(state),hasSignal:NTSignal(state),at:ProcessInfo.processInfo.systemUptime)
    }
    func stop() {
        var detached = true
        if let io {
            AudioDeviceStop(aggregate,io)
            detached = AudioDeviceDestroyIOProcID(aggregate,io) == noErr
            self.io = nil
        }
        if aggregate != 0 {
            if AudioHardwareDestroyAggregateDevice(aggregate) == noErr { detached = true }
            aggregate = 0
        }
        if tap != 0 {
            if #available(macOS 14.2,*) { AudioHardwareDestroyProcessTap(tap) }
            tap = 0
        }
        // If both teardown calls failed, Core Audio might still own the
        // callback. It may not reference deallocated memory.
        if let state,detached { NTDestroyLevel(state) }
        state = nil
    }
    deinit { stop() }
}
