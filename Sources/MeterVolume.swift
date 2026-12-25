import Foundation

struct MeterVolume:Equatable,Sendable,Identifiable {
    let id:String
    let title:String
    let root:URL
    let total:Int64
    let free:Int64
    var share:Double { total > 0 ? min(1,max(0,1-Double(free)/Double(total))):0 }

    static func read(selected:Set<String>,all:Bool) -> [Self] {
        let boot = URL(fileURLWithPath:"/",isDirectory:true)
        let keys:Set<URLResourceKey> = [.volumeNameKey,.volumeUUIDStringKey,.volumeIsLocalKey]
        var result = [Self]()
        var known = Set<String>()
        let candidates = all || selected.contains(where:{ !$0.isEmpty }) ?
            FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys:Array(keys),options:[.skipHiddenVolumes]) ?? []:[]
        for url in [boot]+candidates where url.isFileURL {
            let root = url.standardizedFileURL
            guard let identity = try? root.resourceValues(forKeys:keys),identity.volumeIsLocal == true else { continue }
            // No path-based substitution. The same mount point can be
            // occupied by a completely different disk after ejection.
            guard let key = root.path == "/" ? "":identity.volumeUUIDString,
                  known.insert(key).inserted,all || selected.contains(key) else { continue }
            guard let size = try? root.resourceValues(forKeys:[.volumeTotalCapacityKey,.volumeAvailableCapacityForImportantUsageKey,.volumeAvailableCapacityKey]),
                  let total = size.volumeTotalCapacity,total > 0,
                  let plain = size.volumeAvailableCapacity else { continue }
            // macOS answers 0 to the first question for every disk except the one it runs from.
            let free = max(Int64(plain),size.volumeAvailableCapacityForImportantUsage ?? 0)
            result.append(.init(id:key,title:identity.volumeName ?? root.lastPathComponent,root:root,total:Int64(total),
                                free:min(Int64(total),max(0,free))))
        }
        return result
    }
    static func selected(_ id:String,in items:[Self]) -> Self? { items.first { $0.id == id } }
    func stillMounted() -> Bool {
        if id.isEmpty { return root.path == "/" }
        let current = URL(fileURLWithPath:root.path,isDirectory:true)
        return (try? current.resourceValues(forKeys:[.volumeUUIDStringKey]))?.volumeUUIDString == id
    }
}
