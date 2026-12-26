import Foundation
import CryptoKit

struct WidgetRecipe:Codable,Equatable,Sendable,Identifiable {
    let id:String
    let name:String
    var version:Int?
    var view:String?
    var entry:String?
    var panel:String?
    var panelWidth:Double?
    var panelHeight:Double?
    var command:String?
    var network:[String]?
    var icon:String?
    var size:Double?
    var interval:Double?
    var timeout:Double?
    var web:Bool { view == "web" }
    var needsConsent:Bool { web || command != nil }
    var span:Double { min(4,max(1,size ?? 2)) }
    var period:TimeInterval { max(10,min(86400,interval ?? 300)) }
    var limit:TimeInterval { min(60,max(1,timeout ?? 15)) }
    var dimensions:CGSize { .init(width:min(760,max(250,panelWidth ?? 352)),height:min(600,max(182,panelHeight ?? 258))) }
    var executable:String? { command.map { $0.hasPrefix("./") ? String($0.dropFirst(2)):$0 } }

    static func validID(_ id:String) -> Bool {
        !id.isEmpty && id.utf8.count <= 72 && !id.hasPrefix(".") && id.utf8.allSatisfy {
            (48...57).contains($0) || (97...122).contains($0) || (65...90).contains($0) || [45,46,95].contains($0)
        }
    }
    static func validHost(_ name:String) -> Bool {
        let parts = name.split(separator:".",omittingEmptySubsequences:false)
        return name.utf8.count <= 253 && parts.count >= 2 && name == name.lowercased() &&
            parts.allSatisfy { part in
                !part.isEmpty && part.utf8.count <= 63 && part.first != "-" && part.last != "-" &&
                part.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) || $0 == 45 }
            }
    }
}

enum RecipeIssue:Error,Equatable,Sendable {
    case folder,description,version,invalid,duplicate,large,notAllowed,changed,timeout,command,invalidOutput,web,disabled
}

struct WidgetFiles:Sendable {
    let recipe:WidgetRecipe
    let digest:String
    let files:[String:Data]
    static let countLimit = 128
    static let byteLimit = 6*1024*1024

    static func validPath(_ path:String) -> Bool {
        guard !path.isEmpty,!path.hasPrefix("/"),!path.contains("\\"),
              !path.contains("\0"),path.utf8.count < 256 else { return false }
        let parts = path.split(separator:"/",omittingEmptySubsequences:false)
        return parts.count <= 8 && parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }
    /// Files are read once. The WebKit handler and optional process only
    /// receive this immutable copy, even if the source changes mid-run.
    static func read(_ source:URL) throws -> WidgetFiles {
        let fm = FileManager.default
        let root = source.standardizedFileURL
        guard root.isFileURL,
              let attrs = try? root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
              attrs.isDirectory == true,attrs.isSymbolicLink != true else { throw RecipeIssue.folder }
        let keys:[URLResourceKey] = [.isRegularFileKey,.isDirectoryKey,.fileSizeKey,.isSymbolicLinkKey]
        var issue = false
        guard let files = fm.enumerator(at:root,includingPropertiesForKeys:keys,options:[.skipsHiddenFiles],
                                        errorHandler:{ _,_ in issue = true;return false }) else { throw RecipeIssue.folder }
        var blob = [String:Data](),total = 0,visited = 0
        let base = root.path+"/"
        let resolved = root.resolvingSymlinksInPath().path+"/", fields = Set(keys)
        for case let item as URL in files {
            try Task.checkCancellation()
            visited += 1
            guard visited <= countLimit else { throw RecipeIssue.large }
            let info = try item.resourceValues(forKeys:fields)
            let path = item.standardizedFileURL.path
            guard path.hasPrefix(base),info.isSymbolicLink != true,
                  item.resolvingSymlinksInPath().path.hasPrefix(resolved) else { throw RecipeIssue.invalid }
            let key = String(path.dropFirst(base.count))
            guard validPath(key) else { throw RecipeIssue.invalid }
            if info.isDirectory == true { continue }
            guard info.isRegularFile == true,let length = info.fileSize,length >= 0,length <= byteLimit-total else { throw RecipeIssue.large }
            let handle = try FileHandle(forReadingFrom:item)
            defer { try? handle.close() }
            let bytes = try handle.read(upToCount:length+1) ?? Data()
            guard bytes.count == length,blob[key] == nil else { throw RecipeIssue.changed }
            total += bytes.count
            blob[key] = bytes
        }
        if issue { throw RecipeIssue.folder }
        guard let raw = blob["widget.json"],raw.count < 65536,
              let manifest = try? JSONDecoder().decode(WidgetRecipe.self,from:raw) else { throw RecipeIssue.description }
        guard (manifest.version ?? 1) == 1 else { throw RecipeIssue.version }
        guard WidgetRecipe.validID(manifest.id),!manifest.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              manifest.name.count <= 90,["web","command","text","native","push"].contains(manifest.view ?? "text"),
              (manifest.network ?? []).count <= 12,(manifest.network ?? []).allSatisfy(WidgetRecipe.validHost) else { throw RecipeIssue.invalid }
        if manifest.web {
            guard let file = manifest.entry,blob[file] != nil else { throw RecipeIssue.invalid }
        } else if manifest.panel != nil || manifest.entry != nil { throw RecipeIssue.invalid }
        if let panel = manifest.panel,blob[panel] == nil { throw RecipeIssue.invalid }
        if let command = manifest.executable {
            guard validPath(command),blob[command]?.isEmpty == false else { throw RecipeIssue.invalid }
        } else if manifest.view == "command" { throw RecipeIssue.invalid }
        var digest = SHA256()
        for name in blob.keys.sorted() {
            try Task.checkCancellation()
            guard let data = blob[name] else { continue }
            let field = Data(name.utf8)
            digest.update(data:Data("\(field.count)/\(data.count)/".utf8))
            digest.update(data:field);digest.update(data:data)
        }
        return WidgetFiles(recipe:manifest,digest:Data(digest.finalize()).base64EncodedString(),files:blob)
    }

    func unpack(at root:URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        for (name,bytes) in files {
            guard Self.validPath(name) else { throw RecipeIssue.invalid }
            let resource = root.appendingPathComponent(name)
            try fm.createDirectory(at:resource.deletingLastPathComponent(),withIntermediateDirectories:true)
            try bytes.write(to:resource,options:.withoutOverwriting)
            try fm.setAttributes([.posixPermissions:name == recipe.executable ? 0o700:0o600],ofItemAtPath:resource.path)
        }
    }
}

struct WidgetPacket:Equatable,Sendable {
    static let cap = 65536
    let data:Data
    let title:String
    let subtitle:String
    let status:String
    let progress:Double?
    let glyph:String?
    let link:URL?
    init(_ input:Data) throws {
        guard input.count <= Self.cap,let s = String(data:input,encoding:.utf8) else { throw RecipeIssue.invalidOutput }
        let line = s.trimmingCharacters(in:.whitespacesAndNewlines)
        var fields:[String:Any] = [:]
        if line.hasPrefix("{") || line.hasPrefix("[") {
            guard let obj = try? JSONSerialization.jsonObject(with:input) else { throw RecipeIssue.invalidOutput }
            fields = obj as? [String:Any] ?? [:]
            data = input
        } else {
            fields["title"] = String(line.prefix(500))
            data = try JSONSerialization.data(withJSONObject:fields)
        }
        func text(_ field:String) -> String? {
            (fields[field] as? String).map { String($0.prefix(500)) }
        }
        title = text("title") ?? text("text") ?? ""
        subtitle = text("subtitle") ?? text("detail") ?? ""
        status = text("status") ?? ""
        progress = (fields["progress"] as? Double).map { min(1,max(0,$0)) }
        glyph = text("icon")
        if let target = (text("url") ?? text("link")).flatMap(URL.init(string:)),
           target.scheme == "https",target.host != nil,target.user == nil,target.password == nil { link = target }
        else { link = nil }
    }
}

struct WidgetInbox {
    let folder:URL
    static let enabledKey = "dock.widget.inbox"
    static let update = Notification.Name("ua.obriy.notchly.widget.inbox")
    static var current:Self {
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let id = Bundle.main.bundleIdentifier ?? "Notchly"
        return Self(folder:base.appendingPathComponent(id,isDirectory:true).appendingPathComponent("WidgetData",isDirectory:true))
    }
    func url(_ id:String) throws -> URL {
        guard WidgetRecipe.validID(id) else { throw RecipeIssue.invalid }
        return folder.appendingPathComponent(id+".json")
    }
    func push(_ id:String,_ bytes:Data,enabled:Bool) throws {
        guard enabled else { throw RecipeIssue.disabled }
        let dest = try url(id)
        let packet = try WidgetPacket(bytes)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try packet.data.write(to:dest,options:.atomic)
    }
    func last(_ id:String) -> (WidgetPacket,Date)? {
        guard let dest = try? url(id),
              let info = try? dest.resourceValues(forKeys:[.contentModificationDateKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isSymbolicLink == false,(info.fileSize ?? Int.max) <= WidgetPacket.cap,
              let data = try? Data(contentsOf:dest),let packet = try? WidgetPacket(data) else { return nil }
        return (packet,info.contentModificationDate ?? Date())
    }
    static func run(_ args:[String]) -> Int32 {
        do {
            guard args.count == 2 || args.count == 3,args[0] == "push" else { throw RecipeIssue.invalid }
            var bytes = Data()
            if args.count == 3 { bytes = Data(args[2].utf8) }
            else {
                while bytes.count <= WidgetPacket.cap,
                      let next = try FileHandle.standardInput.read(upToCount:WidgetPacket.cap+1-bytes.count),
                      !next.isEmpty { bytes.append(next) }
            }
            try current.push(args[1],bytes,enabled:UserDefaults.standard.bool(forKey:enabledKey))
            DistributedNotificationCenter.default().postNotificationName(update,object:Bundle.main.bundleIdentifier,userInfo:nil,deliverImmediately:true)
            return 0
        } catch {
            let text = "Widget update declined. Enable local updates and check the id and payload.\n"
            try? FileHandle.standardError.write(contentsOf:Data(text.utf8))
            return 1
        }
    }
}
