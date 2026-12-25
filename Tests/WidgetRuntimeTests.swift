import Foundation

@main @MainActor
struct WidgetRuntimeTests {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("widget")
        let fm = FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite = "notchly.local.test."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { try? fm.removeItem(at:root); prefs.removePersistentDomain(forName:suite) }
        let inbox = WidgetInbox(folder:root.appendingPathComponent("messages"))
        let service = LocalWidgets(prefs,inbox:inbox,listen:false)
        let command = folder.appendingPathComponent("runs.sh")
        let manifest = folder.appendingPathComponent("widget.json")
        let desc = #"{"view":"web","id":"sample","name":"Example","command":"./runs.sh","entry":"index.html"}"#
        try Data(desc.utf8).write(to:manifest)
        try Data("<body>Example</body>".utf8).write(to:folder.appendingPathComponent("index.html"))
        try Data("#!/bin/sh\nprintf 'first'".utf8).write(to:command)
        let id = try await service.register(folder)
        func value() -> WidgetReading { service.readings[id]! }
        func wait() async throws {
            for _ in 0..<180 {
                if !value().busy { return }
                try await Task.sleep(for:.milliseconds(25))
            }
            preconditionFailure("widget did not finish")
        }
        precondition(service.list.count == 1 && value().issue == .notAllowed)
        service.use([id],saving:false)
        try await wait()
        precondition(value().packet == nil && value().files == nil)
        let original = value().digest!
        service.approve(id,digest:original)
        try await wait()
        precondition(value().packet?.title == "first" && value().files != nil && value().changed != nil)
        service.use([],saving:false)
        precondition(value().files == nil)
        service.customize(id,name:"Build",seconds:1,width:8)
        let other = LocalWidgets(prefs,inbox:inbox,listen:false)
        precondition(other.find(id)?.title == "Build" && other.find(id)?.period == 10 && other.find(id)?.units == 4)
        try Data("#!/bin/sh\nprintf 'second'".utf8).write(to:command)
        service.use([id],saving:true)
        try await wait()
        precondition(value().packet == nil && value().files == nil && value().issue == .changed)
        precondition(service.find(id)?.approval == nil)
        service.approve(id,digest:original)
        precondition(service.find(id)?.approval == nil)
        service.approve(id,digest:value().digest!)
        try await wait()
        precondition(value().packet?.title == "second")
        service.revoke(id)
        precondition(value().files == nil && value().issue == .notAllowed)
        try fm.removeItem(at:manifest)
        service.refresh(id)
        try await wait()
        precondition(value().issue == .description && service.find(id)?.approval == nil)
        service.unregister(id)
        precondition(service.readings[id] == nil && fm.fileExists(atPath:command.path))
        try service.registerInbox("feed")
        service.setAccepting(true)
        try inbox.push("feed",Data("$(untrusted)".utf8),enabled:service.accepting)
        service.refresh("feed")
        service.setAccepting(false)
        precondition(service.readings["feed"]?.packet?.title == "$(untrusted)" && service.readings["feed"]?.changed != nil)
        do { try service.registerInbox("feed");preconditionFailure() } catch RecipeIssue.duplicate {}
        print("WidgetRuntimeTests passed: consent, reload, removal, CLI feed, independent state")
    }
}
