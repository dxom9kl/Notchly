import Foundation

/// A folder view needs names and dates, never the file data. Show the first
/// batch promptly while a worker enumerates and sorts the complete listing.
struct DockDirectory:Sendable {
    enum Order:String,CaseIterable { case newest,name }
    struct Item:Identifiable,Sendable {
        let url:URL
        let name:String
        let modified:Date
        let folder:Bool
        let remote:Bool
        /// Moved or deleted since somebody put it into the group.
        var missing = false
        var id:URL { url }
        static let keys:Set<URLResourceKey> = [.isDirectoryKey,.isPackageKey,.contentModificationDateKey,
                                                .isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey]
        static func metadata(_ url:URL) -> Self {
            let info = try? url.resourceValues(forKeys:keys)
            let directory = (info?.isDirectory ?? url.hasDirectoryPath) && info?.isPackage != true && url.pathExtension.lowercased() != "app"
            let offline = info?.isUbiquitousItem == true && info?.ubiquitousItemDownloadingStatus != .current
            return Self(url:url,name:url.lastPathComponent,modified:info?.contentModificationDate ?? .distantPast,
                        folder:directory,remote:offline,missing:info == nil)
        }
    }
    struct Batch:Sendable {
        let items:[Item]
        let complete:Bool
    }
    static let page = 96
    static func sorted(_ list:[Item],_ order:Order) -> [Item] {
        list.sorted {
            if order == .newest,$0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    static func read(_ url:URL?,members:[String],order:Order) -> AsyncThrowingStream<Batch,Error> {
        AsyncThrowingStream(bufferingPolicy:.bufferingNewest(2)) { continuation in
            let task = Task.detached(priority:.userInitiated) {
                defer { continuation.finish() }
                var all = [Item]()
                if let url {
                    let files = FileManager.default
                    var error:Error?
                    guard url.isFileURL,let scan = files.enumerator(at:url,includingPropertiesForKeys:Array(Item.keys),
                        options:[.skipsHiddenFiles,.skipsSubdirectoryDescendants,.skipsPackageDescendants],
                        errorHandler:{ _,problem in error = problem;return false }) else {
                        continuation.finish(throwing:CocoaError(.fileReadUnknown))
                        return
                    }
                    while let file = scan.nextObject() as? URL {
                        if Task.isCancelled { return }
                        all.append(autoreleasepool { Item.metadata(file) })
                        if all.count == page {
                            continuation.yield(Batch(items:sorted(all,order),complete:false))
                        }
                    }
                    if let error {
                        continuation.finish(throwing:error)
                        return
                    }
                    if Task.isCancelled { return }
                    all = sorted(all,order)
                } else {
                    var unique = Set<String>()
                    for path in members where unique.insert(path).inserted {
                        if Task.isCancelled { return }
                        all.append(Item.metadata(URL(fileURLWithPath:path)))
                    }
                }
                if !Task.isCancelled { continuation.yield(.init(items:all,complete:true)) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
