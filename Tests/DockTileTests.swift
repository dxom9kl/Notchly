import AppKit

/// Made-up apps, made-up helpers and a preference file of our own. No plug-in of a real app is loaded.
@main
struct DockTileTests {
    /// Apps that bring several icons and only note in their settings which one it is.
    static func spareIcons(_ folder: URL) throws {
        let files = FileManager.default
        precondition(SpareIcon.words(for: "AppIcon-Night2") == ["appiconnight2", "iconnight2", "night2"] && SpareIcon.words(for: "NightOwl") == ["nightowl", "owl"])
        for (key, weight) in [("appIcon", 2), ("DockIconPreference", 2), ("app_icon", 2), ("icon", 1), ("iconTheme", 1), ("replaceBottomInfoWithIcons", 0),
                              ("menuBarIconHidden", 0), ("token", 0), ("showAppIcons", 0)] { precondition(SpareIcon.weight(of: key) == weight, key) }
        func sheet(_ color: NSColor) -> Data {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); color.setFill(); NSRect(x: 0, y: 0, width: 64, height: 64).fill()
            return rep.representation(using: .png, properties: [:])!
        }
        func app(_ name: String, _ info: [String: Any], _ pictures: [String: NSColor]) throws -> String {
            let url = folder.appendingPathComponent(name + ".app"), resources = url.appendingPathComponent("Contents/Resources")
            try files.createDirectory(at: resources, withIntermediateDirectories: true)
            for (file, color) in pictures { try sheet(color).write(to: resources.appendingPathComponent(file)) }
            let all = info.merging(["CFBundleIdentifier": "test.notchly.spare." + name, "CFBundleName": name, "CFBundlePackageType": "APPL"]) { given, _ in given }
            try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
            return url.path
        }
        // The app names its icons, and a file in its folder says which one it is.
        let spare = ["AppIcon-Cat", "AppIcon-Cat2", "AppIcon-Night"].reduce(into: [String: Any]()) { $0[$1] = ["CFBundleIconName": $1] }
        let bird = try app("Birdgram", ["CFBundleIconFile": "AppIcon-Default.icns", "CFBundleIcons": ["CFBundleAlternateIcons": spare]],
                           ["AppIcon-Cat.png": .red, "AppIcon-Cat2.png": .green, "AppIcon-Night.png": .blue])
        let shelf = SpareIcon.shelf(of: bird)!, support = folder.appendingPathComponent("Support")
        precondition(shelf.declared && shelf.icons["cat2"] == "AppIcon-Cat2" && shelf.icons["cat"] == "AppIcon-Cat" && shelf.icons["default"] == "AppIcon-Default")
        let settings = support.appendingPathComponent("Birdgram Desktop/data/bird_settings.json"), stranger = support.appendingPathComponent("Birdgrammar/settings.json")
        for file in [settings, stranger] { try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try Data(#"{"appIcon": "night"}"#.utf8).write(to: stranger)
        precondition(SpareIcon.notes(of: shelf, in: support).isEmpty, "The folder of another app")
        func choose(_ value: String, _ time: TimeInterval) throws -> SpareIcon.Source? {
            try Data(#"{"password": "secret", "look": {"appIcon": "\#(value)", "showIcons": "all"}, "list": [1, 2]}"#.utf8).write(to: settings)
            try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: time)], ofItemAtPath: settings.path)
            let notes = SpareIcon.notes(of: shelf, in: support)
            precondition(notes.map(\.key) == ["appIcon"], "Nothing else of the settings is kept: \(notes)")
            return SpareIcon.choice(in: notes, from: shelf)
        }
        let first = try choose("cat2", 10), second = try choose("AppIcon-Night", 20), usual = try choose("default", 30), unknown = try choose("dog", 40)
        precondition(first == .own("AppIcon-Cat2") && second == .own("AppIcon-Night") && usual == nil && unknown == nil)
        let picture = SpareIcon.draw(.own("AppIcon-Cat2"), of: bird, side: 32).flatMap(NSBitmapImageRep.init(data:)), color = picture?.colorAt(x: 16, y: 16)
        precondition(picture?.pixelsWide == 32 && color.map { $0.greenComponent > 0.8 && $0.redComponent < 0.5 } == true)
        // Without such a list only files with a clear name count, and only a setting that speaks of the icon of the app.
        let boat = try app("Boat", ["CFBundleIconFile": "electron.icns", "CFBundleDocumentTypes": [["CFBundleTypeIconFile": "icon-text.icns"]]],
                           ["icon-sea.png": .cyan, "icon-text.icns": .gray, "tray-icon.png": .gray, "photo.png": .gray])
        let few = SpareIcon.shelf(of: boat)!
        precondition(!few.declared && Set(few.icons.values) == ["icon-sea.png", "electron"], "\(few.icons)")
        precondition(SpareIcon.choice(in: [("DockIconName", "icon-sea.png")], from: few) == .own("icon-sea.png") && SpareIcon.choice(in: [("iconTheme", "sea")], from: few) == nil)
        // A picture of one's own, given as a path.
        let own = folder.appendingPathComponent("my.png")
        try sheet(.orange).write(to: own)
        precondition(SpareIcon.choice(in: [("customAppIcon", own.path)], from: shelf) == .file(own.path) && SpareIcon.choice(in: [("customAppIcon", own.path + "x")], from: shelf) == nil)
        precondition(SpareIcon.choice(in: [("iconName", own.path)], from: shelf) == nil && SpareIcon.draw(.file(own.path), of: bird, side: 48) != nil)
        // An app with one icon, and the ones of macOS.
        let plain = try app("Plain", ["CFBundleIconFile": "AppIcon"], ["AppIcon.icns": .gray, "picture.png": .gray])
        precondition(SpareIcon.shelf(of: plain) == nil && SpareIcon.shelf(of: "/System/Applications/Calculator.app") == nil && SpareIcon.shelf(of: folder.path) == nil)
    }

    @MainActor static func main() async throws {
        let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent("NotchlyTests.DockTile.\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? files.removeItem(at: folder) }
        func app(_ name: String, plugin: String?, there: Bool = true) throws -> String {
            let url = folder.appendingPathComponent(name + ".app"), contents = url.appendingPathComponent("Contents")
            try files.createDirectory(at: contents.appendingPathComponent("PlugIns/Tile.docktileplugin"), withIntermediateDirectories: true)
            if !there { try files.removeItem(at: contents.appendingPathComponent("PlugIns/Tile.docktileplugin")) }
            var info: [String: Any] = ["CFBundleIdentifier": "test.notchly.tile." + name, "CFBundlePackageType": "APPL"]
            info["NSDockTilePlugIn"] = plugin
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            return url.path
        }
        let drawn = try app("Drawn", plugin: "Tile.docktileplugin"), usual = try app("Usual", plugin: nil)
        let missing = try app("Missing", plugin: "Tile.docktileplugin", there: false)
        let elsewhere = try app("Elsewhere", plugin: "../../../Drawn.app/Contents/PlugIns/Tile.docktileplugin")
        precondition(DockTile.isDrawn(by: drawn) && !DockTile.isDrawn(by: usual) && !DockTile.isDrawn(by: folder.path))
        precondition(!DockTile.isDrawn(by: missing) && !DockTile.isDrawn(by: elsewhere), "Only a plug-in that the app itself has")

        // What the helper says and how it ends.
        func answer(_ name: String, _ lines: String, side: Int = 64, patience: TimeInterval = 4) throws -> Data? {
            let url = folder.appendingPathComponent(name)
            try ("#!/bin/sh\n" + lines + "\n").write(to: url, atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return DockTile.draw(drawn, side: side, with: url, patience: patience)
        }
        let echo = try answer("echo", "printf '%s|%s|%s' \"$1\" \"$2\" \"$#\"", side: 384), big = try answer("big", "head -c 3000000 /dev/zero")
        precondition(echo.map { String(decoding: $0, as: UTF8.self) } == drawn + "|384|2" && big?.count == 3_000_000)
        let keeps = try answer("keeps", "printf picture; exit 1"), nothing = try answer("nothing", "exit 0")
        precondition(keeps == nil && nothing == nil, "The app keeps its usual icon")
        precondition(DockTile.draw(drawn, side: 64, with: folder.appendingPathComponent("none")) == nil)
        for (name, lines) in [("hangs", "exec sleep 30"), ("silent", "printf half; exec >&-; exec sleep 30")] {
            let start = Date(), picture = try answer(name, lines, patience: 0.4)
            precondition(picture == nil && Date().timeIntervalSince(start) < 3, "\(name) has to go")
        }

        // Only what the settings of an app say about its icon counts.
        let domain = "test.notchly.tile.\(ProcessInfo.processInfo.processIdentifier)" as CFString
        func set(_ key: String, _ value: String?) {
            CFPreferencesSetValue(key as CFString, value as CFString?, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        defer { ["DockIconPreference", "Letters"].forEach { set($0, nil) } }
        precondition(DockTile.choice(of: domain as String).isEmpty)
        set("Letters", "private")
        precondition(DockTile.choice(of: domain as String).isEmpty)
        set("DockIconPreference", "stars")
        precondition(DockTile.choice(of: domain as String) == "DockIconPreference=stars")

        let version = DockTile.version(of: drawn)
        try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: drawn)
        precondition(version != nil && DockTile.version(of: drawn)! > version! && DockTile.version(of: folder.path + "/none") == nil)

        try spareIcons(folder)

        // Who is asked, and how often.
        final class Studio: @unchecked Sendable {
            let lock = NSLock()
            private var sheets: [String] = [], answer: Data?, choice = "white"
            var asked: [String] { lock.withLock { sheets } }
            func will(_ picture: Data?, _ new: String) { lock.withLock { answer = picture; choice = new } }
            func draw(_ path: String, _ side: Int) -> Data? { lock.withLock { sheets.append("\(path) \(side)"); return answer } }
            func sign() -> DockTile.Sign { lock.withLock { DockTile.Sign(choice: choice) } }
        }
        func sheet(_ side: Int) -> Data {
            NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
        }
        let studio = Studio(), tiles = DockTiles(isDrawn: { $0 == "own" }, sign: { _ in studio.sign() }, draw: { studio.draw($0, $1) })
        var news = 0
        tiles.changed = { news += 1 }
        func settle(_ done: () -> Bool = { false }) async { for _ in 0..<40 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }
        studio.will(sheet(96), "white")
        precondition(tiles.picture("other", side: 96) == nil && tiles.picture("own", side: 96) == nil, "The usual icon stays until the picture is there")
        await settle { news == 1 }
        let first = tiles.picture("own", side: 96)
        precondition(first?.size == NSSize(width: 48, height: 48) && news == 1 && studio.asked == ["own 96"])
        tiles.look()
        await settle()
        precondition(tiles.picture("own", side: 96) === first && studio.asked.count == 1, "Nothing has changed")
        studio.will(sheet(96), "stars")
        tiles.look()
        await settle { news == 2 }
        precondition(tiles.picture("own", side: 96) !== first && news == 2 && studio.asked.count == 2)
        studio.will(sheet(128), "stars")
        _ = tiles.picture("own", side: 128)
        await settle { news == 3 }
        precondition(tiles.picture("own", side: 128)?.size.width == 64 && studio.asked.last == "own 128")
        studio.will(nil, "usual")
        tiles.look()
        await settle { news == 4 }
        precondition(tiles.picture("own", side: 128) == nil && news == 4)
        _ = tiles.picture("own", side: 128)
        tiles.look()
        await settle()
        precondition(studio.asked.count == 4 && tiles.picture("other", side: 96) == nil && !studio.asked.contains { $0.hasPrefix("other") })
        // While the app is in front, a new choice is there within moments.
        tiles.follow("own")
        studio.will(sheet(128), "again")
        for _ in 0..<300 where news < 5 { try? await Task.sleep(for: .milliseconds(10)) }
        precondition(news == 5 && tiles.picture("own", side: 128) != nil)
        tiles.stop()
        print("PASS — whose plug-in counts, the helper that answers, refuses and hangs, spare icons and settings, versions and how often an icon is drawn")
    }
}
