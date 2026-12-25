import AppKit
import UniformTypeIdentifiers

extension FilmStore {
    /// Only originals created by this operation inside the private capture
    /// directory may be removed after a successful, direct export.
    func finalized(_ raw:FilmRaw) {
        let directory = root.appendingPathComponent("Recordings",isDirectory:true).standardizedFileURL
        let file = raw.url.standardizedFileURL
        guard file.deletingLastPathComponent().standardizedFileURL == directory,
              file.lastPathComponent.hasPrefix("Notchly "),file.pathExtension.lowercased() == "mov" else { return }
        let companion = file.deletingPathExtension().appendingPathExtension("camera.mov")
        if raw.camera?.standardizedFileURL == companion { try? FileManager.default.removeItem(at:companion) }
        try? FileManager.default.removeItem(at:file)
        forget(file)
    }
}

@MainActor
final class FilmDelivery {
    let store:FilmStore
    let center:StudioCenter
    init(_ center:StudioCenter) {
        self.center = center
        store = FilmStore(root:center.vault.paths.root.appendingPathComponent("Movies",isDirectory:true))
    }
    var folder:URL {
        if let value = center.defaults.string(forKey:"studio.film.folder"),value.hasPrefix("/") {
            return URL(fileURLWithPath:value,isDirectory:true)
        }
        return center.folder()
    }
    func stem(_ size:CGSize) -> String {
        StudioNaming.base(center.options.movieName,name:tr("Запис","Recording","Запись"),size:size)
    }
    func destination(_ movie:FilmOpened,after:FilmAfter) async throws -> URL {
        let ext = movie.project.export.format.rawValue
        guard after.saves else { return try await store.scratch(ext,stem:stem(movie.job.size)) }
        return FilmStore.unused(folder,stem:stem(movie.job.size),ext:ext)
    }
    func copy(_ url:URL) throws {
        guard FileManager.default.fileExists(atPath:url.path) else { throw FilmError.output }
        center.pasteboard.clearContents()
        guard center.pasteboard.writeObjects([url as NSURL]) else { throw FilmError.output }
    }
    func register(_ url:URL,job:FilmJob) async throws {
        guard center.options.limit != 0 else { return }
        let image = try await job.poster()
        let ext = url.pathExtension.lowercased()
        _ = try await center.vault.movie(url,poster:image,kind:ext == "gif" ? .gif:.movie,limit:center.options.limit)
        center.reload()
    }
    func rendered(_ file:URL,job:FilmJob,after:FilmAfter,reveal:Bool = true) async throws {
        if after.copies { try copy(file) }
        if after.saves { try await register(file,job:job) }
        if after == .show,reveal { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
    func openFolder() {
        Task {
            do {
                let recordings = try await store.folder("Recordings")
                NSWorkspace.shared.open(recordings)
            } catch { center.note(error.localizedDescription) }
        }
    }
    static func chooseOriginal() -> URL? {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = false;dialog.canChooseFiles = true
        dialog.allowedContentTypes = [.movie,.gif]
        dialog.message = FilmError.source.localizedDescription
        return dialog.runModal() == .OK ? dialog.url:nil
    }
}
