import Foundation
import Security

/// Puts Notchly into Applications. A copy that was opened right from a download or a disk image runs from a place
/// that is closed for writing, so it could never update itself there.
struct Installation {
    enum Problem: Error { case damaged }

    /// The copy that is running.
    let app: URL
    /// Where apps belong: for everybody on this Mac, or only for this person.
    let folders: [URL]

    static let current = Installation(app: Bundle.main.bundleURL, folders: [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ])

    /// macOS runs a downloaded app from a random read-only place until the Finder has moved it. Disk images are read-only anyway.
    /// Sparkle asks the same question before it updates. `volumeIsReadOnlyKey` says no for both.
    var isNeeded: Bool {
        var volume = statfs()
        return statfs(app.path, &volume) == 0 && volume.f_flags & UInt32(MNT_RDONLY) != 0
    }

    /// Copies Notchly into Applications and returns the copy. A newer one that is already there stays.
    func install() throws -> URL {
        let files = FileManager.default
        let folder = try writableFolder()
        // A renamed download must still land in its own release channel.
        guard let metadata = NSDictionary(contentsOf:app.appendingPathComponent("Contents/Info.plist")),
              let identifier = metadata["CFBundleIdentifier"] as? String else { throw Problem.damaged }
        let preview = metadata["NotchlyPreview"] as? Bool == true || identifier == "ua.obriy.notch.preview2"
        let name = preview ? "Notchly Preview.app":"Notchly.app"
        let target = folder.appendingPathComponent(name,isDirectory:true)
        if files.fileExists(atPath:target.path) {
            let old = NSDictionary(contentsOf:target.appendingPathComponent("Contents/Info.plist"))
            guard old?["CFBundleIdentifier"] as? String == identifier else { throw Problem.damaged }
        }
        if let old = Self.build(of: target), let new = Self.build(of: app), old.compare(new, options: .numeric) == .orderedDescending { return target }

        let workshop = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? files.removeItem(at: workshop) }
        let copy = workshop.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        try files.copyItem(at: app, to: copy)
        guard Self.isIntact(copy) else { throw Problem.damaged }
        Self.removeDownloadMark(from: copy)
        if files.fileExists(atPath: target.path) {
            _ = try files.replaceItemAt(target, withItemAt: copy, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: copy, to: target)
        }
        return target
    }

    /// Opens the installed copy once the process has quit. The two must not run side by side.
    static func open(_ app: URL, after process: pid_t, with tool: String = "/usr/bin/open") throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; \"$2\" \"$3\"", "sh", String(process), tool, app.path]
        try helper.run()
    }

    private func writableFolder() throws -> URL {
        let files = FileManager.default
        if let folder = folders.first(where: { files.isWritableFile(atPath: $0.path) }) { return folder }
        // People who may not change the Mac's own Applications get theirs, which doesn't have to exist yet.
        guard let own = folders.last else { throw CocoaError(.fileNoSuchFile) }
        try files.createDirectory(at: own, withIntermediateDirectories: true)
        return own
    }

    private static func build(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    /// Nothing is missing or changed.
    private static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    /// The person has already let this app open. With the mark its copy would ask again and run from a random place too.
    private static func removeDownloadMark(from app: URL) {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for item in [app] + inside { removexattr(item.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }
}

/// A file or studio URL always takes priority. Reopening is also the escape
/// hatch when a user has switched off the notch and every menu entry point.
enum AppEntrance:Equatable {
    case panel,settings,files,background
    static func route(pending:Bool,reopen:Bool,notch:Bool,dock:Bool,menu:Bool,shortcut:Bool) -> Self {
        if pending { return .files }
        if notch { return .panel }
        if reopen || (!dock && !menu && !shortcut) { return .settings }
        return .background
    }
    static func older(_ other:Date,pid:Int32,than opened:Date,owner:Int32) -> Bool {
        other < opened || (other == opened && pid < owner)
    }
}
