import Foundation

@main
enum DirectoryTests {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Notchly-FolderTests-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        for i in 0..<9998 {
            let path = root.appendingPathComponent("Item \(i)").path
            precondition(fm.createFile(atPath:path,contents:nil))
        }
        let sub = root.appendingPathComponent("Another folder",isDirectory:true)
        try fm.createDirectory(at:sub,withIntermediateDirectories:false)
        try Data().write(to:root.appendingPathComponent(".hidden"))
        try Data().write(to:sub.appendingPathComponent("nested"))
        let recent = root.appendingPathComponent("Last created.png")
        try Data().write(to:recent)
        try fm.setAttributes([.modificationDate:Date().addingTimeInterval(90)],ofItemAtPath:recent.path)
        var count = 0
        let now = ContinuousClock.now
        var first = Duration.zero
        var result = [DockDirectory.Item]()
        for try await batch in DockDirectory.read(root,members:[],order:.newest) {
            count += 1
            if !batch.complete {
                first = ContinuousClock.now-now
                precondition(batch.items.count == 96 && count == 1)
            } else {
                precondition(batch.items.count == 10_000)
                precondition(batch.items.first?.url.lastPathComponent == recent.lastPathComponent)
                precondition(batch.items.filter(\.folder).count == 1)
                result = batch.items
            }
        }
        let complete = ContinuousClock.now-now
        precondition(count == 2)
        let alpha = DockDirectory.sorted(result,.name)
        precondition(alpha.first?.folder == true && alpha[3].name == "Item 2")
        let list = [sub.path,recent.path,sub.path]
        for try await item in DockDirectory.read(nil,members:list,order:.newest) {
            precondition(item.complete && item.items.count == 2 && item.items.first?.folder == true)
        }
        do {
            for try await _ in DockDirectory.read(root.appendingPathComponent("Missing"),members:[],order:.name) {}
            preconditionFailure("A missing directory must not look empty")
        } catch {}
        let cancel = Task {
            var got = 0
            for try await batch in DockDirectory.read(root,members:[],order:.name) {
                if !batch.complete { got += 1;break }
            }
            return got
        }
        let delivered = try await cancel.value
        precondition(delivered == 1)
        print("DirectoryTests passed. 10,000 metadata entries, batch \(first), complete \(complete), nested and hidden excluded, missing path and cancellation handled")
    }
}
