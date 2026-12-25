import Foundation
import CoreGraphics
import ImageIO

struct StudioRecord:Codable,Identifiable,Hashable,Sendable {
    enum Kind:String,Codable,CaseIterable { case photo,gif,movie }
    let id:UUID
    let generation:UUID
    let kind:Kind
    let created:Date
    let updated:Date
    let name:String
    let width:Int
    let height:Int
    let editable:Bool
    let external:URL?
}

struct StudioLibraryPaths:Sendable {
    let root:URL
    static var current:Self {
        let directory = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let app = directory.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Notchly",isDirectory:true)
        return Self(root:app.appendingPathComponent("Studio",isDirectory:true))
    }
    func record(_ id:UUID) -> URL { root.appendingPathComponent("Items/"+id.uuidString+".json") }
    func render(_ generation:UUID) -> URL { root.appendingPathComponent("Photos/"+generation.uuidString+".png") }
    func project(_ generation:UUID) -> URL { root.appendingPathComponent("Projects/"+generation.uuidString+"."+StudioSnapshot.ext) }
    func image(_ item:StudioRecord) -> URL? { item.kind == .photo ? render(item.generation):item.external }
    func preview(_ item:StudioRecord) -> URL { render(item.generation) }
}

/// Write complete files under a new generation, then commit the metadata in
/// one rename. The old generation stays usable until that rename succeeds.
/// Removing a history row never removes a user's export or original file.
actor StudioVault {
    nonisolated let paths:StudioLibraryPaths
    private let fm = FileManager.default
    private var prepared = false
    private let commit:@Sendable (Data,URL) throws -> Void
    init(_ paths:StudioLibraryPaths = .current,
         commit:@escaping @Sendable (Data,URL) throws -> Void = { try $0.write(to:$1,options:.atomic) }) {
        self.paths = paths
        self.commit = commit
    }
    private func folders() throws {
        guard !prepared else { return }
        for name in ["Items","Photos","Projects"] {
            try fm.createDirectory(at:paths.root.appendingPathComponent(name,isDirectory:true),withIntermediateDirectories:true,
                                   attributes:[.posixPermissions:0o700])
        }
        prepared = true
    }
    private func read(_ url:URL) -> StudioRecord? {
        guard let info = try? url.resourceValues(forKeys:[.fileSizeKey,.isSymbolicLinkKey]),
              info.isSymbolicLink == false,(info.fileSize ?? Int.max) < 65536,
              let bytes = try? Data(contentsOf:url),let record = try? JSONDecoder().decode(StudioRecord.self,from:bytes),
              url.lastPathComponent == record.id.uuidString+".json",record.width > 0,record.height > 0,record.name.count <= 512,
              record.external?.isFileURL != false,
              (record.kind == .photo && record.external == nil) || (record.kind != .photo && record.external != nil)
        else { return nil }
        return record
    }
    func items(recentEdit:Bool = true) -> [StudioRecord] {
        let files = (try? fm.contentsOfDirectory(at:paths.root.appendingPathComponent("Items"),includingPropertiesForKeys:[.fileSizeKey],options:.skipsHiddenFiles)) ?? []
        return files.compactMap { file -> StudioRecord? in
            guard file.pathExtension == "json",let item = read(file),fm.fileExists(atPath:paths.preview(item).path) else { return nil }
            return item
        }.sorted { a,b in
            let left = recentEdit ? a.updated:a.created,right = recentEdit ? b.updated:b.created
            return left == right ? a.id.uuidString > b.id.uuidString:left > right
        }
    }
    func open(_ record:StudioRecord) throws -> StudioSnapshot {
        guard let current = read(paths.record(record.id)),current.kind == .photo else { throw StudioFailure.expired }
        if current.editable,let scene = try? StudioSnapshot.open(paths.project(current.generation)) { return scene }
        let flat = try StudioSnapshot.open(paths.render(current.generation))
        return .init(page:flat.page,source:flat.source,name:current.name)
    }
    /// Local editable history is opt-in. Redacted and cropped photos always
    /// use the exported pixels, including their thumbnails and clipboard data.
    @discardableResult
    func store(_ scene:StudioSnapshot,output:StudioOutput,limit:Int,editable:Bool,
               replacing id:UUID? = nil,now:Date = Date()) throws -> StudioRecord? {
        guard limit != 0 else { return nil }
        let keep = editable && !scene.page.sensitive && scene.page.crop == scene.source.image.studioBounds &&
                   !scene.page.correction.cutout && !scene.page.layers.contains(where:\.hidden)
        let data = keep ? (try? scene.archive()):nil
        return try put(preview:output,kind:.photo,file:nil,name:scene.name,project:data,id:id,limit:limit,now:now)
    }

    @discardableResult
    func movie(_ file:URL,poster:CGImage,kind:StudioRecord.Kind,limit:Int,now:Date = Date()) throws -> StudioRecord? {
        guard limit != 0 else { return nil }
        guard kind != .photo,file.isFileURL,fm.fileExists(atPath:file.path) else { throw StudioFailure.input }
        let match = items().first(where:{ $0.external?.standardizedFileURL == file.standardizedFileURL })
        return try put(preview:.init(image:poster,scale:1),kind:kind,file:file,
                       name:file.deletingPathExtension().lastPathComponent,project:nil,id:match?.id,limit:limit,now:now)
    }
    private func put(preview:StudioOutput,kind:StudioRecord.Kind,file:URL?,name:String,project:Data?,id:UUID?,limit:Int,now:Date) throws -> StudioRecord {
        try Task.checkCancellation()
        let flat = try preview.encode(.png,quality:1)
        try folders()
        let old = id.flatMap { read(paths.record($0)) }
        let row = StudioRecord(id:old?.id ?? UUID(),generation:UUID(),kind:kind,created:old?.created ?? now,
                               updated:now,name:String(name.prefix(512)),width:preview.image.width,height:preview.image.height,
                               editable:project != nil,external:file)
        do {
            try flat.write(to:paths.preview(row),options:.atomic)
            if let project { try project.write(to:paths.project(row.generation),options:.atomic) }
            try Task.checkCancellation()
            let bytes = try JSONEncoder().encode(row)
            guard bytes.count < 65536 else { throw StudioFailure.write }
            // The record is the commit point. Until it succeeds the previous
            // generation remains the only item visible to the library.
            try commit(bytes,paths.record(row.id))
        } catch {
            clean(row)
            throw error
        }
        if let old { clean(old) }
        if limit > 0 {
            let order = items().filter { $0.id != row.id }
            for extra in order.dropFirst(max(0,min(50,limit)-1)) { try? remove(extra.id) }
        }
        return row
    }
    func remove(_ id:UUID) throws {
        let url = paths.record(id)
        guard let row = read(url) else { return }
        try fm.removeItem(at:url)
        clean(row)
    }
    func clear() throws {
        for item in items() { try remove(item.id) }
    }
    private func clean(_ record:StudioRecord) {
        try? fm.removeItem(at:paths.preview(record))
        try? fm.removeItem(at:paths.project(record.generation))
    }
    func cleanOrphans(before deadline:Date = Date().addingTimeInterval(-86400)) {
        let active = Set(items().map(\.generation))
        for folder in ["Photos","Projects"] {
            let dir = paths.root.appendingPathComponent(folder)
            let files = (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey])) ?? []
            for url in files {
                guard [StudioSnapshot.ext,"png"].contains(url.pathExtension),
                      let key = UUID(uuidString:url.deletingPathExtension().lastPathComponent),!active.contains(key),
                      let changed = try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,changed < deadline else { continue }
                try? fm.removeItem(at:url)
            }
        }
    }
}
