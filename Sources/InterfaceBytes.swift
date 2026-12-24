import Foundation
import Darwin

/// Kernel traffic counters only. No packet data, addresses or connection
/// records leave this function. Counter identities are used only for deltas.
struct InterfaceBytes:Sendable,Equatable {
    var received:UInt64
    var sent:UInt64

    static func read() -> [String:Self] {
        var mib:[Int32] = [CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0]
        var count = 0
        guard sysctl(&mib,6,nil,&count,nil,0) == 0,count > 0,count <= 8_000_000 else { return [:] }
        var bytes = Data(count:count)
        let ok = bytes.withUnsafeMutableBytes { raw in sysctl(&mib,6,raw.baseAddress,&count,nil,0) }
        guard ok == 0,count <= bytes.count else { return [:] }
        return decode(bytes.prefix(count)) { index in
            var chars = [CChar](repeating:0,count:Int(IF_NAMESIZE))
            guard if_indextoname(index,&chars) != nil else { return nil }
            return String(cString:chars)
        }
    }
    static func decode(_ data:Data,name:(UInt32)->String?) -> [String:Self] {
        var values = [String:Self]()
        data.withUnsafeBytes { raw in
            let minimum = MemoryLayout<if_msghdr2>.size
            var offset = 0
            while offset+4 <= raw.count {
                let length = Int(raw.loadUnaligned(fromByteOffset:offset,as:UInt16.self))
                guard length >= 4,offset+length <= raw.count else { break }
                defer { offset += length }
                guard raw[offset+3] == UInt8(RTM_IFINFO2),length >= minimum else { continue }
                let header = raw.loadUnaligned(fromByteOffset:offset,as:if_msghdr2.self)
                guard header.ifm_flags & IFF_UP != 0,header.ifm_flags & IFF_RUNNING != 0,
                      header.ifm_flags & IFF_LOOPBACK == 0,
                      let interface = name(UInt32(header.ifm_index)),
                      interface.hasPrefix("en") || interface.hasPrefix("pdp_ip") || interface.hasPrefix("ppp") else { continue }
                // utun and a physical interface can carry the same packet.
                let key = interface+"-"+String(header.ifm_index)
                values[key] = .init(received:header.ifm_data.ifi_ibytes,sent:header.ifm_data.ifi_obytes)
            }
        }
        return values
    }
    struct Rate:Equatable,Sendable { let down,up:Double }

    static func rate(from old:[String:Self],to next:[String:Self],seconds:Double) -> Rate? {
        guard seconds.isFinite,seconds > 0.05,seconds < 30 else { return nil }
        var rx = 0.0,tx = 0.0,available = false
        for (name,counts) in next {
            guard let before = old[name],counts.received >= before.received,counts.sent >= before.sent else { continue }
            available = true
            rx += Double(counts.received-before.received)/seconds
            tx += Double(counts.sent-before.sent)/seconds
        }
        return available ? Rate(down:rx,up:tx):nil
    }
}
