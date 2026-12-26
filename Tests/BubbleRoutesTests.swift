import AppKit
import UniformTypeIdentifiers

@main
struct BubbleRoutesTests {
    @MainActor static func main() async throws {
        let id = "BubbleRoutesTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: id)!
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }

        // A bundle with an empty executable. Nothing in this test launches an app.
        func app(_ name: String, identifier: String? = nil, executable: String? = nil) throws -> URL {
            let url = root.appendingPathComponent(name + ".app", isDirectory: true)
            let macOS = url.appendingPathComponent("Contents/MacOS")
            try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
            let binary = executable ?? name
            var plist = ["CFBundleExecutable": binary, "CFBundlePackageType": "APPL"]
            plist["CFBundleIdentifier"] = identifier
            try PropertyListEncoder().encode(plist).write(to: url.appendingPathComponent("Contents/Info.plist"))
            try Data().write(to: macOS.appendingPathComponent(binary))
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: macOS.appendingPathComponent(binary).path)
            return url
        }
        let reader = try app("Reader"), editor = try app("Editor")
        let folder = root.appendingPathComponent("Папка 1", isDirectory: true)
        let moved = root.appendingPathComponent("Папка 2", isDirectory: true)
        let link = root.appendingPathComponent("Shortcut")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        let text = root.appendingPathComponent("Document.txt")
        let photo = root.appendingPathComponent("Photo.png")
        let missing = root.appendingPathComponent("Missing.txt")
        let remote = URL(string: "https://example.invalid/")!
        try Data().write(to: text)
        try Data().write(to: photo)

        let routes = BubbleRoutes(defaults: defaults)
        [folder, folder, link, remote, missing, reader, text].forEach(routes.pinFolder)
        [reader, reader, remote, missing, folder, text].forEach(routes.pinApp)
        precondition(routes.folders == [folder] && routes.apps == [reader])
        try fm.moveItem(at: folder, to: moved)
        let restored = BubbleRoutes(defaults: defaults)
        precondition(restored.folders == [moved] && restored.apps == [reader])
        restored.removeApp(reader)
        restored.removeFolder(moved)
        let empty = BubbleRoutes(defaults: defaults)
        precondition(empty.folders.isEmpty && empty.apps.isEmpty)

        let matches = await BubbleRoutes.commonApps(for: [text, text, photo]) { type in
            type == .png ? [editor, editor, folder] : [reader, editor, editor, folder]
        }
        precondition(matches == [editor])
        let disjoint = await BubbleRoutes.commonApps(for: [text, photo]) { $0 == .png ? [reader] : [editor] }
        precondition(disjoint.isEmpty)
        for files in [[], [remote], [missing], Array(repeating: text, count: 257)] {
            let results = await BubbleRoutes.commonApps(for: files) { _ in preconditionFailure() }
            precondition(results.isEmpty)
        }
        let tg = try app("Telegram", identifier: "ru.keepcoder.Telegram")
        let ayu = try app("AyuGram", identifier: "one.ayugram.AyuGramDesktop")
        let second = try app("AyuGram backup", identifier: "one.ayugram.AyuGramDesktop", executable: "AyuGram")
        let fork = try app("Alpha", identifier: "local.fork")
        let another = try app("Beta", identifier: "local.fork")
        let alias = root.appendingPathComponent("AyuGram link.app", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: ayu)
        let candidates = [another, fork, folder, ayu, tg, second, alias, reader, missing, remote, ayu, tg]
        let quick = BubbleRoutes.telegramClients(candidates)
        precondition(quick == [tg, ayu, fork, another, reader])
        // No file-type match, even for a large or mixed selection, removes the quick row.
        precondition(empty.addTelegram(ayu) && empty.addTelegram(second))
        precondition(!empty.addTelegram(folder) && !empty.addTelegram(remote))
        precondition(empty.telegram == [ayu] && empty.isExtra(ayu))
        precondition(empty.ordinaryApps([reader, ayu, second, editor]) == [reader, editor])
        let reopened = BubbleRoutes(defaults: defaults)
        precondition(reopened.telegram == [ayu])
        reopened.removeTelegram(ayu)
        precondition(BubbleRoutes(defaults: defaults).telegram.isEmpty)
        let others = try (1...14).map { try app("Client \($0)", identifier: "test.client.\($0)") }
        precondition(BubbleRoutes.telegramClients(Array(others.reversed())) == others)
        print("PASS — Telegram priority, forks with shared IDs, manual shortcuts, duplicates, aliases and 14 clients")

        let discord = try app("Discord", identifier: "com.hnc.Discord")
        let messages = try app("Messages", identifier: "com.apple.MobileSMS")
        let wa = try app("WhatsApp", identifier: "net.whatsapp.WhatsApp")
        let metadata = wa.appendingPathComponent("Contents/Info.plist")
        var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: metadata), format: nil) as! [String: Any]
        info["CFBundleDocumentTypes"] = [["LSItemContentTypes": ["public.image"]]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: metadata)
        let mixed = [text, photo]
        precondition(BubbleRoutes.handoff(for: discord, files: mixed) == .manual)
        precondition(BubbleRoutes.handoff(for: messages, files: mixed) == .compose)
        precondition(BubbleRoutes.handoff(for: ayu, files: mixed) == .direct)
        precondition(BubbleRoutes.handoff(for: wa, files: [photo]) == .direct)
        precondition(BubbleRoutes.handoff(for: wa, files: mixed) == .manual)
        precondition(BubbleRoutes.handoff(for: wa, files: [moved]) == .manual)
        print("PASS — messenger handoff, native compose, unsupported attachments and mixed batches")

        let validated = try await BubbleRoutes.validate([text, photo], in: reader)
        precondition(validated == reader)
        for files in [[], [text, missing], [remote]] {
            do {
                _ = try await BubbleRoutes.validate(files, in: reader)
                preconditionFailure("A partial selection must not be sent")
            } catch is CocoaError {}
        }
        empty.pinFolder(moved)
        empty.pinApp(editor)
        try fm.removeItem(at: moved)
        try fm.removeItem(at: editor)
        let afterDeletion = BubbleRoutes(defaults: defaults)
        precondition(afterDeletion.folders.isEmpty && afterDeletion.apps.isEmpty)
        print("PASS — bubble favorites, moves, removals, common apps and complete file selections")
    }
}
