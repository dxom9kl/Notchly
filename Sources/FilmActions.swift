import AppKit
import UniformTypeIdentifiers

enum FilmOutput {
    case save,saveAs,copy,share
}

extension FilmDocument {
    private func choose(ext:String,stem:String,folder:URL? = nil,action:@escaping (URL)->Void) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        if let type = UTType(filenameExtension:ext) { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = stem+"."+ext
        if let folder { panel.directoryURL = folder }
        transport.stop()
        presentDialog(panel,action)
    }
    func projectCopy() {
        guard !busy else { return }
        let value = current.project
        // Recordings lie in a hidden folder of Notchly. Their projects are found from everywhere.
        let beside = source.url.deletingLastPathComponent(),hidden = beside.path.hasPrefix(delivery.store.root.path)
        choose(ext:FilmProject.ext,stem:filename,folder:original.file?.deletingLastPathComponent() ?? (hidden ? delivery.folder:beside)) { [weak self] url in
            guard let self else { return }
            startWork(tr("Збереження проєкту","Saving project","Сохранение проекта")) { doc in
                try await Task.detached(priority:.utility) { try value.write(url) }.value
                doc.note(tr("Правки збережено. Залиш оригінал поруч із проєктом.",
                            "Edits saved. Keep the source beside the project.",
                            "Правки сохранены. Храни исходник рядом с проектом."))
            }
        }
    }
    func captionsFile() {
        let title = FilmCaptions.srt(edit)
        guard !title.isEmpty else { return }
        choose(ext:"srt",stem:filename) { [weak self] url in
            do { try Data(title.utf8).write(to:url,options:.atomic);self?.note(url.lastPathComponent) }
            catch { self?.note(error.localizedDescription,error:true) }
        }
    }
    func importCaptions() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        if let srt = UTType(filenameExtension:"srt") { panel.allowedContentTypes = [srt] }
        transport.stop()
        guard panel.runModal() == .OK,let file = panel.url else { return }
        startWork(tr("Читання субтитрів","Reading captions","Чтение субтитров")) { doc in
            let entries = try await Task.detached(priority:.userInitiated) { [duration=doc.duration] in
                guard (try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 5_000_000 else { throw FilmError.input }
                return FilmCaptions.read(try String(contentsOf:file,encoding:.utf8),duration:duration)
            }.value
            if !entries.isEmpty {
                doc.job = nil
                doc.replaceCaptions(entries)
            } else {
                doc.note(tr("Перевір формат SRT.","Check the SRT file.","Проверь формат SRT."),error:true)
            }
        }
    }
    func wallpaper(desk:Bool = false) {
        guard !busy else { return }
        let file:URL
        if desk {
            guard let screen = NSScreen.main,let url = NSWorkspace.shared.desktopImageURL(for:screen) else { return }
            file = url
        } else {
            let dialog = NSOpenPanel();dialog.allowedContentTypes = [.image]
            transport.stop()
            guard dialog.runModal() == .OK,let url = dialog.url else { return }
            file = url
        }
        startWork(tr("Підготовка фону","Preparing background","Подготовка фона")) { doc in
            let data = try await Task.detached(priority:.userInitiated) {
                guard let image = StudioRaster.image(file,maxSide:3840) else { throw StudioFailure.input }
                return try StudioOutput(image:image,scale:1).encode(.jpeg,quality:0.92)
            }.value
            try Task.checkCancellation()
            guard data.count < 16_000_000 else { throw StudioFailure.input }
            doc.job = nil
            doc.alter {
                $0.style.wallpaper = data;$0.style.backdrop = nil
                if $0.style.frame.kind == .plain { $0.style.frame.kind = .card }
            }
        }
    }
    func upload() {
        let desk = delivery.center.cloud
        guard desk.canSendMovies,!busy else { return }
        transport.stop()
        let job = current.job
        desk.stage { options,folder in
            let file = folder.appendingPathComponent("Prepared."+job.profile.format.rawValue)
            // Re-render even when the original could otherwise pass through.
            // Only the selected result, without camera or editing sidecars,
            // can reach the confirmation panel.
            try await job.write(to:file,allowPassThrough:false)
            let media = try CloudPayload(file,type:job.profile.format == .gif ? .gif:.mp4)
            let poster = try await job.poster()
            return CloudDraft(file:media,preview:poster,dimensions:job.size,settings:options,staging:folder)
        }
    }
    func render(_ mode:FilmOutput) {
        guard !busy else { return }
        if mode == .saveAs || (mode == .save && privateDestination == nil) {
            let stem = filename+" · "+tr("Монтаж","Edited","Монтаж")
            let ext = profile.format.rawValue
            choose(ext:ext,stem:stem,folder:privateDestination?.deletingLastPathComponent() ?? delivery.folder) { [weak self] file in
                self?.output(file,mode:mode,replace:true)
            }
        } else if mode == .save {
            output(privateDestination,mode:mode,replace:true)
        } else if lastExportRevision == revision,let exportURL,FileManager.default.fileExists(atPath:exportURL.path) {
            do { try provide(exportURL,mode:mode) }
            catch { note(error.localizedDescription,error:true) }
        } else { output(nil,mode:mode,replace:false) }
    }

    private func provide(_ file:URL,mode:FilmOutput) throws {
        switch mode {
        case .copy:
            try delivery.copy(file)
            note(tr("Скопійовано","Copied","Скопировано"))
        case .share:shareFile(file)
        default:note(file.lastPathComponent)
        }
    }
    func reveal() {
        let path = [exportURL,source.url].compactMap { $0 }.first { FileManager.default.fileExists(atPath:$0.path) }
        if let path { NSWorkspace.shared.activateFileViewerSelecting([path]) }
    }
    func output(_ destination:URL?,mode:FilmOutput,replace:Bool) {
        guard !busy else { return }
        let render = current.job,version = revision
        let title = tr("Експорт","Export","Экспорт")+" "+profile.format.rawValue.uppercased()
        startWork(title) { doc in
            let url:URL
            if let destination { url = destination }
            else { url = try await doc.delivery.store.scratch(render.profile.format.rawValue,stem:doc.filename) }
            doc.progress = 0
            let token = doc.workID
            try await render.write(to:url,replace:replace) { [weak doc] portion in
                Task { @MainActor [weak doc] in
                    guard let doc,let active = doc.progress,doc.workID == token else { return }
                    doc.progress = max(active,max(0,min(1,portion)))
                }
            }
            if destination != nil {
                doc.privateDestination = url;doc.saveRevision = version
                do { try await doc.delivery.register(url,job:render) }
                catch { doc.note(error.localizedDescription,error:true);return }
            }
            doc.exportURL = url;doc.lastExportRevision = version
            try doc.provide(url,mode:mode)
        }
    }
    func startWork(_ label:String,perform:@escaping @MainActor (FilmDocument) async throws -> Void) {
        guard !busy else { return }
        transport.stop()
        message = nil;processing = label;workID = UUID()
        job = Task { @MainActor [self] in
            defer { job = nil;progress = nil;processing = nil;cancelWork = {} }
            do { try await perform(self) }
            catch is CancellationError { note(tr("Скасовано","Canceled","Отменено")) }
            catch { note(error.localizedDescription,error:true) }
        }
        cancelWork = { [weak self] in self?.job?.cancel() }
    }
    @discardableResult func escape() -> Bool {
        if busy { cancelWork() }
        else if message != nil { message = nil }
        else if cropping { cropMode(false) }
        else if pane != nil { pane = nil }
        else if selected != nil { selected = nil }
        else if transport.playing { transport.toggle() }
        else { return false }
        return true
    }
    func handle(_ event:NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command,.control,.option,.shift])
        if event.keyCode == 53 { return escape() }
        guard !busy else { return false }
        if flags == .command || flags == [.shift,.command] {
            switch event.keyCode {
            case 6:undo(flags.contains(.shift))
            case 1:render(flags.contains(.shift) ? .saveAs:.save)
            case 8:render(.copy)
            case 2:if let focus { duplicate(focus) } else { return false }
            case 123:transport.seekOutput(0)
            case 124:transport.seekOutput(transport.timeline.duration)
            default:return false
            }
            return true
        }
        guard !flags.contains(.command),!flags.contains(.control) else { return false }
        switch event.keyCode {
        case 49:if cropping { cropMode(false) };transport.toggle()
        case 123,124:
            let up = event.keyCode == 124
            if flags.contains(.option) { transport.jump(forward:up) }
            else { transport.advance((up ? 1.0:-1.0)*(flags.contains(.shift) ? 1:snap)) }
        case 115:transport.seekOutput(0)
        case 119:transport.seekOutput(transport.timeline.duration)
        case 51,117:if let selected { remove(selected) } else { return false }
        case 34:clip(start:true,time:transport.time)
        case 31:clip(start:false,time:transport.time)
        case 46:transport.mute()
        case 8:add(.cut)
        case 7:add(.zoom)
        case 17:add(.title)
        case 11:add(.mask)
        default:return false
        }
        return true
    }
}
