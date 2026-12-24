import Foundation

/// Only directory names and identities. No databases, browser preferences,
/// saved credentials, history or web page contents are opened.
enum DockBrowser:String,Sendable,CaseIterable {
    case chrome = "com.google.Chrome"
    case edge = "com.microsoft.edgemac"
    case brave = "com.brave.Browser"
    case chromium = "org.chromium.Chromium"
    case beta = "com.google.Chrome.beta"
    case canary = "com.google.Chrome.canary"
    case dev = "com.google.Chrome.dev"
    case testing = "com.google.Chrome.forTesting"
    var directory:String {
        switch self {
        case .chrome:"Google/Chrome"
        case .edge:"Microsoft Edge"
        case .brave:"BraveSoftware/Brave-Browser"
        case .chromium:"Chromium"
        case .beta:"Google/Chrome Beta"
        case .canary:"Google/Chrome Canary"
        case .dev:"Google/Chrome Dev"
        case .testing:"Google/Chrome for Testing"
        }
    }
    init?(app:URL) {
        guard app.pathExtension.lowercased() == "app",let id = Bundle(url:app)?.bundleIdentifier else { return nil }
        self.init(rawValue:id)
    }
    static var support:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
    }
    struct Profile:Identifiable,Equatable,Sendable {
        let id:String
        let identity:String
        var badge:String { id == "Default" ? "D":String(id.dropFirst(8)) }
        static func accepts(_ name:String) -> Bool {
            if name == "Default" { return true }
            let value = name.dropFirst(8)
            return name.hasPrefix("Profile ") && (1...8).contains(value.utf8.count) &&
                value.utf8.allSatisfy { (48...57).contains($0) }
        }
        static func read(_ folder:URL) -> Self? {
            let name = folder.lastPathComponent
            guard Self.accepts(name),let metadata = try? FileManager.default.attributesOfItem(atPath:folder.path),
                  metadata[.type] as? FileAttributeType == .typeDirectory,
                  let node = metadata[.systemFileNumber] as? NSNumber else { return nil }
            let created = (metadata[.creationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return Self(id:name,identity:node.stringValue+"."+String(Int64(created*1000)))
        }
    }
    func profiles(in support:URL = Self.support) -> [Profile] {
        let root = support.appendingPathComponent(directory,isDirectory:true)
        guard let paths = try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) else { return [] }
        return paths.compactMap(Profile.read).sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    func arguments(_ item:DockEntry,fresh:Bool,incognito:Bool,support:URL = Self.support) -> [String]? {
        var args:[String] = []
        if let name = item.options["profile"] {
            guard Profile.accepts(name),
                  let entry = Profile.read(support.appendingPathComponent(directory,isDirectory:true).appendingPathComponent(name,isDirectory:true)),
                  item.options["profileID"].map({ $0 == entry.identity }) ?? true else { return nil }
            args += ["--profile-directory="+name,"--ignore-profile-directory-if-not-exists"]
        }
        if incognito { args.append(self == .edge ? "--inprivate":"--incognito") }
        if fresh || incognito { args.append("--new-window") }
        return args
    }
}

extension DockEntry {
    var browserBadge:String? {
        guard kind == .application,let folder = options["profile"],DockBrowser.Profile.accepts(folder) else { return nil }
        return folder == "Default" ? "D":String(folder.dropFirst(8))
    }
    var profileLabel:String? {
        guard let badge = browserBadge else { return nil }
        return badge == "D" ? tr("Типовий","Default","Основной"):tr("Профіль ","Profile ","Профиль ")+badge
    }
    func assigning(_ profile:DockBrowser.Profile?,asCopy:Bool) -> Self {
        var result = self
        if asCopy { result.id = UUID();result.alias = "" }
        result.options["profile"] = profile?.id
        result.options["profileID"] = profile?.identity
        return result
    }
}

extension DockProfile {
    /// Reject a conflict before replacing the original pin. Eager in-place
    /// edits can let sanitizing a temporary key erase a neighboring profile.
    @discardableResult
    mutating func browser(_ id:UUID,profile:DockBrowser.Profile?,copy:Bool) -> Bool {
        guard let index = items.firstIndex(where:{ $0.id == id && $0.kind == .application }) else { return false }
        let replacement = items[index].assigning(profile,asCopy:copy)
        guard !items.contains(where:{ $0.id != replacement.id && $0.pinKey == replacement.pinKey }) else { return false }
        if copy { items.insert(replacement,at:index+1) } else { items[index] = replacement }
        return true
    }
}
