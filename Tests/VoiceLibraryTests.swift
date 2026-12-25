import Foundation

@main
struct VoiceLibraryTests {
    static func main() throws {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? fm.removeItem(at:scratch) }
        let local = scratch.appendingPathComponent("local",isDirectory:true)
        let disk = scratch.appendingPathComponent("disk",isDirectory:true)
        let files = VoiceLibrary(local:local,destination:disk)
        let one = try files.newRecording(), two = try files.newRecording()
        precondition(one != two)
        let marker = Data("fixture only".utf8)
        try marker.write(to:one)
        precondition(files.finish(one) == .init(url:one,recovered:true))
        precondition(!fm.fileExists(atPath:disk.path))
        try fm.createDirectory(at:disk,withIntermediateDirectories:true)
        let target = disk.appendingPathComponent(one.lastPathComponent)
        try Data("existing fixture".utf8).write(to:target)
        precondition(files.finish(one).recovered)
        let data = try Data(contentsOf:target)
        precondition(data != marker)
        try marker.write(to:two)
        let result = files.finish(two)
        precondition(!result.recovered && !fm.fileExists(atPath:two.path))
        let saved = try Data(contentsOf:result.url)
        precondition(saved == marker)
        let list = files.list(history:[result.url,result.url,one,two])
        precondition(Set(list) == [result.url,one] && list.count == 2)
        let localOnly = VoiceLibrary(local:local,destination:local)
        precondition(!localOnly.finish(one).recovered && fm.fileExists(atPath:one.path))
        let link = scratch.appendingPathComponent("link",isDirectory:true)
        try fm.createSymbolicLink(at:link,withDestinationURL:disk)
        let linked = VoiceLibrary(local:local,destination:link)
        precondition(linked.finish(one).recovered)
        print("PASS — disconnected, conflicting, linked and local folders preserve takes, verified handoff and recovery")
    }
}
