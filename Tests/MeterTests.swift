import Foundation
import Darwin

@main
struct MeterTests {
    static func main() {
        let root = URL(fileURLWithPath:"/Volumes/Export",isDirectory:true)
        let a = MeterVolume(id:"a",title:"Export",root:root,total:640,free:128)
        let b = MeterVolume(id:"b",title:"Export",root:root,total:960,free:820)
        precondition(MeterVolume.selected("a",in:[a,b]) == a && MeterVolume.selected("a",in:[b]) == nil)
        precondition(a.share == 0.8 && !a.stillMounted())
        let available = MeterVolume.read(selected:[""],all:false)
        precondition(available.count == 1 && available[0].total > 0 && available[0].stillMounted())
        let initial = ["en0":InterfaceBytes(received:4_294_967_290,sent:13_000_000_000)]
        let more = ["en0":InterfaceBytes(received:4_294_967_390,sent:13_000_005_000)]
        let rate = InterfaceBytes.rate(from:initial,to:more,seconds:2.5)
        precondition(rate == .init(down:40,up:2000))
        precondition(InterfaceBytes.rate(from:more,to:initial,seconds:1) == nil)
        precondition(InterfaceBytes.rate(from:initial,to:["en1":more["en0"]!],seconds:1) == nil)
        precondition(InterfaceBytes.rate(from:more,to:more,seconds:1) == .init(down:0,up:0))
        for n:Double in [-1,0,0.05,30,100,.infinity,.nan] {
            precondition(InterfaceBytes.rate(from:initial,to:more,seconds:n) == nil)
        }
        var messages = Data()
        for index in 1...5 {
            var m = if_msghdr2()
            m.ifm_type = UInt8(RTM_IFINFO2)
            m.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size)
            m.ifm_index = UInt16(index)
            m.ifm_flags = IFF_UP | IFF_RUNNING
            if index == 3 { m.ifm_flags |= IFF_LOOPBACK }
            if index == 4 { m.ifm_flags = IFF_UP }
            m.ifm_data.ifi_ibytes = 15_127_456_087
            m.ifm_data.ifi_obytes = 2_000
            withUnsafeBytes(of:&m) { messages.append(contentsOf:$0) }
        }
        messages.append(Data([0,0,0,18]))
        let result = InterfaceBytes.decode(messages) { $0 == 2 ? "utun0":"en"+String($0) }
        precondition(result.count == 2 && result["en1-1"]?.received == 15_127_456_087 && result["en5-5"]?.sent == 2000)
        for count in 0..<MemoryLayout<if_msghdr2>.size {
            precondition(InterfaceBytes.decode(messages.prefix(count)) { _ in "en1" }.isEmpty)
        }
        print("PASS — boot volume, external disk replacement, 64-bit counters, interface switches, sleep gaps and truncated snapshots")
    }
}
