import Foundation
import CoreAudio
import NotchlyFader

@main
struct MixerTests {
    typealias Buffers = UnsafeMutableAudioBufferListPointer
    // Finite numeric array fixtures only. No device, permission, recording,
    // audio file or playback is opened by this test.
    static func bank(_ count:Int,interleaved:Bool,left:Float,right:Float) -> Buffers {
        let result = AudioBufferList.allocate(maximumBuffers:interleaved ? 1:2)
        result.unsafeMutablePointer.pointee.mNumberBuffers = interleaved ? 1:2
        for i in result.indices {
            let n = interleaved ? count*2:count
            let ptr = UnsafeMutablePointer<Float>.allocate(capacity:n)
            for j in 0..<n { ptr[j] = (interleaved ? j%2:i) == 0 ? left:right }
            result[i] = AudioBuffer(mNumberChannels:interleaved ? 2:1,mDataByteSize:UInt32(n*4),mData:ptr)
        }
        return result
    }
    static func freeBank(_ list:Buffers) {
        for buffer in list { buffer.mData?.deallocate() }
        list.unsafeMutablePointer.deallocate()
    }
    static func run(_ source:Bool,_ destination:Bool) {
        let input = bank(1024,interleaved:source,left:3,right:-2)
        let output = bank(1024,interleaved:destination,left:0,right:0)
        let fader = NTCreateLevel(100)!
        defer { freeBank(input);freeBank(output);NTDestroyLevel(fader) }
        func sample(_ i:Int,_ j:Int) -> Float {
            let p = output[destination ? 0:j].mData!.assumingMemoryBound(to:Float.self)
            return p[destination ? 2*i+j:i]
        }
        var before:Float = 1
        for value in [100,50,0,2,18,41,99,172,0,100] {
            NTSetLevel(fader,UInt32(value))
            precondition(NTAttenuate(fader,input.unsafePointer,output.unsafeMutablePointer))
            for frame in 0..<1024 {
                let actual = sample(frame,0)/3
                precondition(abs(actual+sample(frame,1)/2)<0.0001)
                precondition((0...1).contains(actual))
                precondition(abs(actual-before)<0.002)
                before = actual
            }
            precondition(abs(before-Float(min(value,100))/100) < 0.0001)
        }
        precondition(NTBlocks(fader) == 10 && !NTFailed(fader) && NTSignal(fader))
        let empty = bank(1024,interleaved:source,left:0,right:.nan)
        let denied = NTCreateLevel(51)!
        defer { freeBank(empty);NTDestroyLevel(denied) }
        precondition(NTAttenuate(denied,empty.unsafePointer,output.unsafeMutablePointer))
        precondition(!NTSignal(denied) && NTBlocks(denied) == 1)
        precondition(sample(1,0) == 0 && sample(1,1) == 0)
        output[0].mDataByteSize -= 1
        precondition(!NTAttenuate(fader,input.unsafePointer,output.unsafeMutablePointer))
        precondition(NTFailed(fader))
    }
    final class Route:LevelRoute {
        let plan:MixerPlan
        var level:Int
        var stopped = 0
        var valid = true
        init(_ value:MixerPlan,_ amount:Int) { plan = value;level = amount }
        func set(_ percent:Int) { level = percent }
        func running() -> Bool { valid && stopped == 0 }
        func stop() { stopped += 1 }
    }
    // Mutations on this fixture are separated by awaits on the sole
    // engine. It has no background timers or real IO.
    final class DeviceList:@unchecked Sendable {
        var data:[String:MixerPlan]?
        var denied = true
        var opened = [Route]()
    }
    static func engineChecks(_ plan:MixerPlan) async {
        let bus = DeviceList()
        let aux = MixerPlan(device:plan.device,processes:[.init(object:8,pid:8000,client:"aux")])
        let both = ["test":plan,"aux":aux]
        bus.data = both
        let desk = MixerEngine(list:{bus.data},connect:{ choice,level in
            guard !bus.denied else { throw MixerError.access }
            let route = Route(choice,level)
            bus.opened.append(route)
            return route
        })
        var state = await desk.scan()
        precondition(state.choices == both && bus.opened.isEmpty)
        state = await desk.adjust("test",percent:43)
        precondition(state.levels.isEmpty && state.error == nil && bus.opened.isEmpty)
        state = await desk.adjust("test",percent:43,approved:aux)
        precondition(state.error == .changed && bus.opened.isEmpty)
        state = await desk.adjust("test",percent:43,approved:plan)
        precondition(state.error == .access && state.levels.isEmpty && bus.opened.isEmpty)
        bus.denied = false
        state = await desk.adjust("test",percent:34,approved:plan)
        precondition(state.levels == ["test":34] && state.error == nil)
        state = await desk.adjust("test",percent:-22)
        precondition(state.levels == ["test":0] && bus.opened.count == 1)
        state = await desk.adjust("aux",percent:50,approved:aux)
        precondition(state.levels == ["test":0,"aux":50])
        state = await desk.adjust("test",percent:100)
        precondition(state.levels == ["aux":50] && bus.opened[0].stopped == 1 && bus.opened[1].running())
        bus.opened[1].valid = false
        state = await desk.scan()
        precondition(state.error == .failed && state.levels.isEmpty && bus.opened[1].stopped == 1)
        let other = MixerPlan.Device(object:231,uid:"Headphones",rate:48000,channels:2,
                                     transport:kAudioDeviceTransportTypeBluetooth,inputStreams:0)
        for changed in [MixerPlan(device:other,processes:plan.processes),
                        MixerPlan(device:plan.device,processes:[.init(object:777,pid:101,client:"test")])] {
            bus.data = both
            state = await desk.adjust("test",percent:31,approved:plan)
            precondition(state.levels == ["test":31])
            bus.data = ["test":changed]
            state = await desk.scan()
            precondition(state.levels.isEmpty && state.error == .changed && bus.opened.last?.stopped == 1)
            state = await desk.adjust("test",percent:45,approved:plan)
            precondition(state.levels.isEmpty && state.error == .changed)
        }
        bus.data = both
        _ = await desk.adjust("test",percent:50,approved:plan)
        bus.data = [:]
        state = await desk.scan()
        precondition(state.levels.isEmpty && state.choices.isEmpty && bus.opened.last?.stopped == 1)
        bus.data = both
        _ = await desk.adjust("test",percent:2,approved:plan)
        bus.data = nil
        state = await desk.scan()
        precondition(state.levels.isEmpty && state.error == .unsupported)
        let last = state.serial
        bus.data = both
        state = await desk.scan()
        precondition(state.error == nil && state.serial > last)
        // An app that only pauses gets its level back, also one that was changed in the meantime.
        let me = MixerPlan(device:plan.device,processes:[.init(object:9,pid:getppid(),client:"me")])
        bus.data = ["me":me]
        _ = await desk.adjust("me",percent:20,approved:me)
        bus.data = [:]
        state = await desk.scan()
        precondition(state.levels == ["me":20] && bus.opened.last?.stopped == 1)
        state = await desk.adjust("me",percent:30)
        precondition(state.levels == ["me":30] && bus.opened.last?.level == 20)
        bus.data = ["me":me]
        state = await desk.scan()
        precondition(state.levels == ["me":30] && bus.opened.last?.level == 30 && bus.opened.last?.stopped == 0)
        state = await desk.adjust("me",percent:100)
        precondition(state.levels.isEmpty && bus.opened.last?.stopped == 1)
        bus.data = both
        _ = await desk.scan()
        _ = await desk.adjust("test",percent:77,approved:plan)
        _ = await desk.adjust("aux",percent:25,approved:aux)
        await desk.reset()
        state = await desk.reset()
        precondition(state.levels.isEmpty && state.choices.isEmpty && bus.opened.allSatisfy { $0.stopped == 1 })
    }
    static func main() async {
        for a in [true,false] { for b in [true,false] { run(a,b) } }
        typealias Device = MixerPlan.Device
        func device(_ kind:UInt32 = kAudioDeviceTransportTypeBuiltIn,_ channels:UInt32 = 2,
                    _ inputs:Int = 0,_ rate:Double = 48_000) -> Device {
            Device(object:19,uid:"Output",rate:rate,channels:channels,transport:kind,inputStreams:inputs)
        }
        let p = MixerPlan.Process(object:777,pid:54321,client:"test")
        let plan = MixerPlan(device:device(),processes:[p])
        precondition(plan.valid && plan.continues(on:plan) && !plan.continues(on:nil))
        for changed in [device(kAudioDeviceTransportTypeAirPlay),device(kAudioDeviceTransportTypeAggregate),
                        device(1,2,1),device(1,1),device(1,6),device(1,2,0,.nan)] {
            precondition(!changed.supported && !plan.continues(on:.init(device:changed,processes:[p])))
        }
        precondition(!plan.continues(on:.init(device:device(1,2,0,44_100),processes:[p])))
        precondition(!plan.continues(on:.init(device:device(),processes:[.init(object:777,pid:1212,client:"test")])))
        precondition(!MixerPlan(device:device(),processes:[.init(object:1,pid:getpid(),client:"test")]).valid)
        precondition(!MixerPlan(device:device(),processes:[]).valid)
        var health = MixerPlan.Health(start:11)
        precondition(health.accepts(blocks:0,error:false,at:11.6))
        precondition(!health.accepts(blocks:0,error:false,at:12.6))
        precondition(health.accepts(blocks:1,error:false,at:13))
        precondition(!health.accepts(blocks:1,error:false,at:15.6))
        precondition(!health.accepts(blocks:12,error:true,at:19.7))
        var silent = MixerPlan.Health(start:0)
        precondition(silent.accepts(blocks:45,error:false,hasSignal:false,at:1))
        precondition(!silent.accepts(blocks:99,error:false,hasSignal:false,at:2.51))
        precondition(silent.accepts(blocks:109,error:false,hasSignal:true,at:2.6))
        await engineChecks(plan)
        print("PASS — 40,960 stereo frame pairs, attenuation only, smooth gain, explicit scope, no-input routes, watchdog, route & PID changes")
    }
}
