import Foundation

@main
struct LocalWidgetTests {
    static func main() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("WidgetTests-"+UUID().uuidString)
        let root = directory.appendingPathComponent("clock")
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:directory) }
        func put(_ name:String,_ value:String) throws {
            try Data(value.utf8).write(to:root.appendingPathComponent(name))
        }
        let manifest = #"{"id":"test-1","name":"Clock","size":7,"interval":1,"command":"./report","timeout":1}"#
        try put("widget.json",manifest)
        try put("report","#!/bin/sh\nprintf 'hello'\n")
        let files = try WidgetFiles.read(root)
        precondition(files.recipe.period == 10 && files.recipe.span == 4 && files.recipe.limit == 1)
        do { _ = try await WidgetJob.execute(files,approved:nil);fatalError() } catch RecipeIssue.notAllowed {}
        try put("report","#!/bin/sh\nprintf 'changed'\n")
        let edited = try WidgetFiles.read(root)
        precondition(files.digest != edited.digest)
        do { _ = try await WidgetJob.execute(edited,approved:files.digest);fatalError() } catch RecipeIssue.notAllowed {}
        let result = try await WidgetJob.execute(files,approved:files.digest)
        precondition(result.title == "hello")
        try put("report","#!/bin/sh\nexec /bin/sleep 4\n")
        let slow = try WidgetFiles.read(root)
        do { _ = try await WidgetJob.execute(slow,approved:slow.digest);fatalError() } catch RecipeIssue.timeout {}
        let cancelled = Task { try await WidgetJob.execute(slow,approved:slow.digest) }
        try await Task.sleep(for:.milliseconds(100))
        cancelled.cancel()
        do { _ = try await cancelled.value;fatalError() } catch is CancellationError {}
        try put("report","#!/bin/sh\nprintf 'done'; exec 1>&-; exit 3\n")
        let failed = try WidgetFiles.read(root)
        do { _ = try await WidgetJob.execute(failed,approved:failed.digest);fatalError() } catch RecipeIssue.command {}
        try put("report","#!/bin/sh\nprintf '%65536s' 'tail'\n")
        let full = try WidgetFiles.read(root)
        let packetAtLimit = try await WidgetJob.execute(full,approved:full.digest)
        precondition(packetAtLimit.title == "tail")
        try put("report","#!/bin/sh\nprintf '%65537s' 'overflow'\n")
        let excess = try WidgetFiles.read(root)
        do { _ = try await WidgetJob.execute(excess,approved:excess.digest);fatalError() } catch RecipeIssue.invalidOutput {}
        try fm.createSymbolicLink(at:root.appendingPathComponent("outside"),withDestinationURL:directory)
        do { _ = try WidgetFiles.read(root);fatalError() } catch RecipeIssue.invalid {}
        try fm.removeItem(at:root.appendingPathComponent("outside"))
        try put("widget.json",manifest.replacingOccurrences(of:"./report",with:"../report"))
        do { _ = try WidgetFiles.read(root);fatalError() } catch RecipeIssue.invalid {}
        try put("widget.json",#"{"id":"example","name":"Timer","version":2}"#)
        do { _ = try WidgetFiles.read(root);fatalError() } catch RecipeIssue.version {}
        try put("widget.json",#"{"id":"example","name":"Timer","view":"web","entry":"index.html","network":["*"]}"#)
        do { _ = try WidgetFiles.read(root);fatalError() } catch RecipeIssue.invalid {}
        let inbox = WidgetInbox(folder:directory.appendingPathComponent("inbox"))
        let bytes = Data(#"{"title":"A","progress":2,"status":"green","link":"https://example.com"}"#.utf8)
        do { try inbox.push("demo",bytes,enabled:false);fatalError() } catch RecipeIssue.disabled {}
        try inbox.push("demo",bytes,enabled:true)
        let packet = inbox.last("demo")!.0
        precondition(packet.title == "A" && packet.progress == 1 && packet.link?.host == "example.com")
        let text = "$(nothing); echo <html>"
        try inbox.push("demo",Data(text.utf8),enabled:true)
        precondition(inbox.last("demo")?.0.title == text)
        do { try inbox.push("../a",bytes,enabled:true);fatalError() } catch RecipeIssue.invalid {}
        do { _ = try WidgetPacket(Data(repeating:97,count:100000));fatalError() } catch RecipeIssue.invalidOutput {}
        for name in ["countdown","github-actions"] {
            let sample = URL(fileURLWithPath:"Resources/Widgets",isDirectory:true).appendingPathComponent(name)
            if fm.fileExists(atPath:sample.path) {
                let package = try WidgetFiles.read(sample)
                precondition(package.recipe.id == name && package.recipe.needsConsent && package.recipe.web)
            }
        }
        print("PASS — bounded input, isolated copies, consent, edits, timeout, links, web manifests and CLI payloads")
    }
}
