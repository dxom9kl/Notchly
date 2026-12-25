import Foundation

/// Installs made-up apps from one temporary folder into another.
@main
struct InstallationTests {
    static let files = FileManager.default
    static let root = files.temporaryDirectory.appendingPathComponent("InstallationTests-\(UUID().uuidString)", isDirectory: true)
    static let mark = "com.apple.quarantine"

    static func main() throws {
        defer { try? files.removeItem(at: root) }
        for flags in 0..<64 {
            let files = flags & 1 != 0,reopen = flags & 2 != 0,notch = flags & 4 != 0
            let route = AppEntrance.route(pending:files,reopen:reopen,notch:notch,
                                          dock:flags & 8 != 0,menu:flags & 16 != 0,shortcut:flags & 32 != 0)
            if files { precondition(route == .files) }
            else if notch { precondition(route == .panel) }
            else if reopen || flags & 56 == 0 { precondition(route == .settings) }
            else { precondition(route == .background) }
        }
        let now = Date()
        precondition(AppEntrance.older(now,pid:123,than:now,owner:124))
        precondition(!AppEntrance.older(now,pid:124,than:now,owner:123))
        precondition(!AppEntrance.older(now+4,pid:122,than:now,owner:123))
        print("PASS 64 launch and reopen combinations, deterministic simultaneous launch order")
        let applications = try folder("Applications"), own = root.appendingPathComponent("Own", isDirectory: true)
        let target = applications.appendingPathComponent("Notchly.app")

        // The Mac's own apps stand on a volume that nobody can write to, like every app that runs right from a download.
        precondition(Installation(app: URL(fileURLWithPath: "/System/Applications/Calculator.app"), folders: []).isNeeded)

        let first = try app("Downloads/Notchly 2.app", build: "9")
        let installation = Installation(app: first, folders: [applications, own])
        precondition(!installation.isNeeded)
        var place = try installation.install()
        precondition(place.path == target.path && build(target) == "9" && files.fileExists(atPath: first.path))

        // The copy loses the mark of a download everywhere, the download itself keeps it.
        precondition(marks(first) == 3 && marks(target) == 0)

        // A newer build replaces an older one, also when the number gets longer, and nothing of the old one stays.
        try "old".write(to: target.appendingPathComponent("Contents/Resources/old.txt"), atomically: true, encoding: .utf8)
        let newer = try app("Image/Notchly.app", build: "10")
        place = try Installation(app: newer, folders: [applications, own]).install()
        precondition(place.path == target.path && build(target) == "10" && !files.fileExists(atPath: target.appendingPathComponent("Contents/Resources/old.txt").path))

        // An old download doesn't take the newer one away.
        place = try installation.install()
        precondition(place.path == target.path && build(target) == "10")

        // Marks of the Finder are no damage.
        let marked = try app("Marked/Notchly.app", build: "10"), hidden = [UInt8](repeating: 0, count: 8) + [0x40] + [UInt8](repeating: 0, count: 23)
        precondition(setxattr(marked.appendingPathComponent("Contents/Resources/text.txt").path, "com.apple.FinderInfo", hidden, 32, 0, 0) == 0)
        place = try Installation(app: marked, folders: [applications, own]).install()
        precondition(place.path == target.path && build(target) == "10")

        // Installation from a read-only Preview volume never replaces the
        // main build, even when the user renamed the download in Finder.
        let preview = try app("Test/Notchly 2.app",build:"22",preview:true)
        let alternate = try Installation(app:preview,folders:[applications,own]).install()
        precondition(alternate.lastPathComponent == "Notchly Preview.app")
        precondition(build(target) == "10" && build(alternate) == "22")
        _ = try Installation(app:newer,folders:[applications,own]).install()
        precondition(build(target) == "10" && build(alternate) == "22")

        // A damaged download changes nothing.
        let damaged = try app("Damaged/Notchly.app", build: "11")
        try "other".write(to: damaged.appendingPathComponent("Contents/Resources/text.txt"), atomically: true, encoding: .utf8)
        do {
            _ = try Installation(app: damaged, folders: [applications, own]).install()
            preconditionFailure("A damaged app was installed")
        } catch Installation.Problem.damaged {}
        precondition(build(target) == "10")

        // Without the right to write into Applications the app goes to the person's own folder.
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: applications.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: applications.path) }
        place = try Installation(app: newer, folders: [applications, own]).install()
        precondition(place.path == own.appendingPathComponent("Notchly.app").path && build(place) == "10")

        // The installed copy opens only after the running one has quit.
        let running = Process(), sign = root.appendingPathComponent("opened it's \"here\"")
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["30"]
        try running.run()
        try Installation.open(sign, after: running.processIdentifier, with: "/usr/bin/touch")
        Thread.sleep(forTimeInterval: 0.6)
        precondition(!files.fileExists(atPath: sign.path))
        running.terminate()
        running.waitUntilExit()
        let end = Date().addingTimeInterval(10)
        while !files.fileExists(atPath: sign.path), Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        precondition(files.fileExists(atPath: sign.path))
        print("PASS — read-only places, installing, replacing older copies, keeping newer ones, download marks, damaged downloads and opening the copy")
    }

    private static func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A small signed app with the mark that browsers leave on downloads.
    private static func app(_ name: String, build: String, preview:Bool = false) throws -> URL {
        let app = try folder(name), contents = app.appendingPathComponent("Contents")
        for part in ["MacOS", "Resources"] { try files.createDirectory(at: contents.appendingPathComponent(part), withIntermediateDirectories: true) }
        try files.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/Notchly").path)
        let info: NSDictionary = ["CFBundleIdentifier": preview ? "ua.obriy.notch.preview2":"test.notchly.installation", "NotchlyPreview":preview, "CFBundleExecutable": "Notchly", "CFBundlePackageType": "APPL", "CFBundleVersion": build]
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try "text".write(to: contents.appendingPathComponent("Resources/text.txt"), atomically: true, encoding: .utf8)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", app.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        precondition(sign.terminationStatus == 0)
        let value = Array("0081;00000000;Test;".utf8)
        for item in [app, contents.appendingPathComponent("MacOS/Notchly"), contents.appendingPathComponent("Resources/text.txt")] {
            precondition(setxattr(item.path, mark, value, value.count, 0, 0) == 0)
        }
        return app
    }

    private static func build(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    private static func marks(_ app: URL) -> Int {
        let inside = files.enumerator(at: app, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
        return ([app] + inside).filter { getxattr($0.path, mark, nil, 0, 0, 0) >= 0 }.count
    }
}
