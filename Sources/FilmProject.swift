import Foundation
import CryptoKit

struct FilmProject:Codable,Equatable {
    static let ext = "notchlyfilm"
    var version = 1
    var name:String
    var bytes:Int
    var duration:Double
    var size:CGSize
    var camera:String?
    var edit:FilmEdit
    var export:FilmExport
    var signals:FilmSignals

    init(_ source:FilmSource,format:FilmContainer = .mp4,camera:FilmSource? = nil,
         edit:FilmEdit? = nil,signals:FilmSignals = FilmSignals()) {
        name = source.url.lastPathComponent
        self.camera = camera?.url.lastPathComponent
        duration = source.duration;size = source.size
        bytes = (try? source.url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        self.edit = edit ?? FilmEdit(duration)
        export = FilmExport(format:format)
        export.fps = source.suggestedRate
        self.signals = signals
    }
    var valid:Bool {
        version == 1 && Self.filename(name) && camera.map(Self.filename) != false && camera != name &&
            bytes > 0 && duration > 0 && duration < 172800 && size.studioAllowed &&
            edit.valid(duration) && FilmTimeline(edit).usable && signals.valid && export.valid
    }
    static func filename(_ name:String) -> Bool {
        !name.isEmpty && name.utf8.count <= 1024 && !name.contains("/") && !name.contains("\0")
            && name != ".." && name != "." && (name as NSString).lastPathComponent == name
    }
    func accepts(_ source:FilmSource) -> Bool {
        size == source.size && abs(source.duration-duration) < 0.003 &&
        (try? source.url.resourceValues(forKeys:[.fileSizeKey]).fileSize) == bytes
    }
    static func read(_ file:URL) throws -> Self {
        guard file.isFileURL,let values = try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              values.isSymbolicLink == false,values.isRegularFile == true,(values.fileSize ?? Int.max) < 160_000_000,
              let data = try? Data(contentsOf:file,options:.mappedIfSafe),
              let project = try? JSONDecoder().decode(Self.self,from:data),project.valid else { throw FilmError.project }
        return project
    }
    /// Store just edit decisions and optional, opt-in telemetry. No path to
    /// another user's home directory or media is embedded in the project.
    func write(_ file:URL) throws {
        guard file.isFileURL,valid,file.pathExtension.lowercased() == Self.ext else { throw FilmError.project }
        let fileName = file.lastPathComponent
        guard fileName != name,fileName != camera else { throw FilmError.output }
        let data = try JSONEncoder().encode(self)
        guard data.count < 160_000_000 else { throw FilmError.project }
        try data.write(to:file,options:.atomic)
    }
}

struct FilmOpened {
    let source:FilmSource
    let camera:FilmSource?
    var project:FilmProject
    var fresh = false
    /// The project that was opened. Its changes belong into it and not to the film.
    var file:URL?
    var missingCamera:Bool { project.camera != nil && camera == nil }
    var job:FilmJob { FilmJob(source:source,camera:camera,signals:project.signals,edit:project.edit,profile:project.export) }
}

actor FilmStore {
    let root:URL
    private let files = FileManager.default
    private var latest = [URL:Int]()
    init(root:URL) { self.root = root }

    func folder(_ leaf:String) throws -> URL {
        let directory = root.appendingPathComponent(leaf,isDirectory:true)
        try files.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return directory
    }

    func recording() throws -> URL {
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX");date.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Notchly "+date.string(from:Date())+" "+UUID().uuidString.prefix(6)
        return try folder("Recordings").appendingPathComponent(String(name)+".mov")
    }
    private func path(_ file:URL) throws -> URL {
        let digest = SHA256.hash(data:Data(file.standardizedFileURL.path.utf8)).map { String(format:"%02x",$0) }.joined()
        return try folder("Projects").appendingPathComponent(digest+"."+FilmProject.ext)
    }
    func save(_ project:FilmProject,source:URL,revision:Int,file opened:URL? = nil) throws {
        let file = try opened ?? path(source)
        guard revision >= (latest[file] ?? 0) else { return }
        try Task.checkCancellation()
        try project.write(file)
        latest[file] = revision
    }
    func forget(_ source:URL) {
        guard let file = try? path(source) else { return }
        latest[file] = nil
        try? files.removeItem(at:file)
    }
    func recentRevision(_ source:URL,file:URL? = nil) -> Int { (try? file ?? path(source)).flatMap { latest[$0] } ?? 0 }

    func create(_ raw:FilmRaw,format:FilmContainer,fps:Int? = nil,edit:(inout FilmEdit)->Void) async throws -> FilmOpened {
        let source = try await FilmSource.load(raw.url)
        var camera:FilmSource?
        if let file = raw.camera { camera = try? await FilmSource.load(file) }
        var project = FilmProject(source,format:format,camera:camera,signals:raw.signals)
        if let fps,(1...120).contains(fps) { project.export.fps = fps }
        edit(&project.edit)
        try save(project,source:source.url,revision:0)
        return .init(source:source,camera:camera,project:project)
    }

    private func local(_ base:URL,name:String) -> URL? {
        guard FilmProject.filename(name) else { return nil }
        let file = base.deletingLastPathComponent().appendingPathComponent(name)
        guard let info = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
              info.isRegularFile == true,info.isSymbolicLink == false else { return nil }
        return file
    }
    func load(_ file:URL,original:URL? = nil) async throws -> FilmOpened {
        let standalone = file.pathExtension.lowercased() == FilmProject.ext
        let source:FilmSource
        var project:FilmProject
        var fresh = false
        if standalone {
            project = try FilmProject.read(file)
            // A recording stays in the folder of Notchly, wherever its project goes.
            let recordings = root.appendingPathComponent("Recordings/"+file.lastPathComponent)
            guard let url = original ?? local(file,name:project.name) ?? local(recordings,name:project.name),
                  let movie = try? await FilmSource.load(url),project.accepts(movie) else { throw FilmError.source }
            source = movie
            project.name = movie.url.lastPathComponent
        } else {
            source = try await FilmSource.load(file)
            let cache = try path(file)
            if let last = try? FilmProject.read(cache),last.accepts(source) { project = last }
            else { project = FilmProject(source,format:source.isGIF ? .gif:.mp4);fresh = true }
        }
        var secondary:FilmSource?
        if let name = project.camera,let file = local(source.url,name:name) {
            secondary = try? await FilmSource.load(file)
        }
        return .init(source:source,camera:secondary,project:project,fresh:fresh,file:standalone ? file.standardizedFileURL:nil)
    }
    /// People see the name when they paste or send the file, so it gets a folder of its own.
    func scratch(_ ext:String,stem:String? = nil) throws -> URL {
        trimTemporary()
        let id = UUID().uuidString
        guard let stem else { return try folder("Exports").appendingPathComponent(id+"."+ext) }
        return try folder("Exports/"+id).appendingPathComponent(stem+"."+ext)
    }
    func trimTemporary(before date:Date = .now.addingTimeInterval(-86400)) {
        guard let dir = try? folder("Exports"),
              let paths = try? files.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey],
                                                           options:.skipsHiddenFiles) else { return }
        for file in paths {
            guard UUID(uuidString:file.deletingPathExtension().lastPathComponent) != nil,
                  let meta = try? file.resourceValues(forKeys:[.contentModificationDateKey,.isDirectoryKey,.isSymbolicLinkKey]),
                  meta.isDirectory == true || ["mp4","gif"].contains(file.pathExtension),meta.isSymbolicLink != true,(meta.contentModificationDate ?? .distantFuture) < date else { continue }
            try? files.removeItem(at:file)
        }
    }
    static func unused(_ folder:URL,stem:String,ext:String) -> URL {
        let files = FileManager.default
        var count = 1
        while count < 10000 {
            let file = folder.appendingPathComponent(stem+(count == 1 ? "":" \(count)")+"."+ext)
            if !files.fileExists(atPath:file.path) { return file }
            count += 1
        }
        return folder.appendingPathComponent(UUID().uuidString+"."+ext)
    }
}
