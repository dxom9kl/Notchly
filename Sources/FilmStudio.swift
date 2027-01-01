import AppKit

/// Owns long recordings separately from the region picker. Device access is
/// never requested by a URL or a shortcut without the preparation panel.
@MainActor
final class FilmStudio {
    let delivery:FilmDelivery
    let movies:FilmWindows
    var center:StudioCenter { delivery.center }
    var store:FilmStore { delivery.store }
    private(set) var recorder:FilmRecorder?
    private var rendering:Task<Void,Never>?
    private var loads = [URL:Task<Void,Never>]()
    private var stopping = false
    var pending:Bool { recorder != nil || rendering != nil || movies.pending }

    init(_ center:StudioCenter) {
        let delivery = FilmDelivery(center)
        self.delivery = delivery
        movies = FilmWindows(delivery)
        center.openMovie = { [weak self] in self?.open($0) }
        center.showRecordings = { [weak delivery] in delivery?.openFolder() }
        center.discardMovie = { [weak self] in self?.discard($0) }
        Task(priority:.background) { [store=delivery.store] in await store.trimTemporary() }
    }
    func interrupt(_ command:StudioCommand) -> Bool {
        if stopping { return true }
        if let recorder {
            if command.recording { recorder.cancel() }
            return true
        }
        return rendering != nil && command.recording
    }
    func start(_ selection:StudioSelection) {
        guard !stopping,recorder == nil,rendering == nil,selection.command.recording else { return }
        let recorder = FilmRecorder(selection,options:center.options,store:store)
        recorder.visible = center.dockWindows
        self.recorder = recorder
        recorder.completion = { [weak self] raw,settings,error in
            guard let self else { return }
            self.recorder = nil
            // The settings have no place for these two, so the choice stays for the next recording.
            self.center.options.options["film.micID"] = settings.plan.micID
            self.center.options.options["film.cameraID"] = settings.plan.cameraID
            if let raw { self.process(raw,settings,error) }
            else if let error { self.center.note(error.localizedDescription) }
        }
        recorder.prepare()
    }
    /// A recording goes into the Trash together with its camera and its edits, but never away from an open editor.
    func discard(_ file:URL) {
        guard !movies.items.values.contains(where:{ $0.doc.source.url.standardizedFileURL == file.standardizedFileURL }) else { return }
        for part in [file,file.deletingPathExtension().appendingPathExtension("camera.mov")] {
            try? FileManager.default.trashItem(at:part,resultingItemURL:nil)
        }
        Task { await store.forget(file) }
    }
    func open(_ file:URL,at time:Double? = nil) {
        let url = file.standardizedFileURL
        guard !stopping,loads[url] == nil,!movies.showIfOpen(url,at:time) else { return }
        loads[url] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { loads[url] = nil }
            do {
                let result:FilmOpened
                do { result = try await store.load(url) }
                catch FilmError.source {
                    guard !stopping,let original = FilmDelivery.chooseOriginal() else { return }
                    result = try await store.load(url,original:original)
                }
                try Task.checkCancellation()
                if !stopping { await movies.edit(result,at:time) }
            } catch is CancellationError {}
            catch { center.note(error.localizedDescription) }
        }
    }

    private func process(_ raw:FilmRaw,_ options:FilmSession,_ error:Error?) {
        let id = UUID()
        let work = Task { @MainActor [self] in
            defer { center.fileJobs[id] = nil;rendering = nil }
            do {
                let video = try await store.create(raw,format:options.format,fps:options.plan.fps) { edit in
                    options.style(&edit,channels:raw.channels)
                }
                let absent = options.plan.inputs.contains { !raw.channels.contains($0) }
                let missing = absent || (options.plan.camera && video.camera == nil) || video.source.sounds < video.project.edit.style.volumes.count
                let issue = error ?? (raw.lostMicrophone ? FilmError.microphoneLost:nil)
                let warning = issue?.localizedDescription ?? (missing ? tr(
                    "Один з пристроїв не передав дані. Перевір доріжки перед експортом.",
                    "One of the sources did not send data. Check the available tracks before exporting.",
                    "Один из источников не передал данные. Проверь дорожки перед экспортом."):nil)
                if options.after == .edit || warning != nil {
                    await keep(video,warning:warning)
                } else {
                    do {
                        try await direct(video,options:options)
                        // A copy is gone with the next ⌘C, so its original stays in the history.
                        if options.after.saves { await store.finalized(raw) }
                        else { try? await delivery.register(video.source.url,job:video.job) }
                    } catch {
                        let reason = error is CancellationError ? tr("Експорт скасовано. Оригінал збережено.",
                            "Export canceled. Original saved.","Экспорт отменён. Исходник сохранён."):error.localizedDescription
                        // Retain the project even when its export task was canceled.
                        await Task { @MainActor in await keep(video,warning:reason) }.value
                    }
                }
            } catch {
                center.note(error.localizedDescription+"\n"+raw.url.path)
            }
        }
        rendering = work
        center.fileJobs[id] = work
    }
    private func keep(_ movie:FilmOpened,warning:String?) async {
        var problem = warning
        do { try await delivery.register(movie.source.url,job:movie.job) }
        catch { problem = problem ?? error.localizedDescription }
        guard !stopping else { return }
        await movies.edit(movie,warning:problem)
    }

    private func direct(_ movie:FilmOpened,options:FilmSession) async throws {
        let file = try await delivery.destination(movie,after:options.after)
        let state = FilmControls(options)
        state.phase = .rendering
        state.cancel = { [weak self] in self?.rendering?.cancel() }
        let visible = (NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main)?.visibleFrame ?? .zero
        let size = FilmTransportHUD.size
        let rect = CGRect(x:visible.midX-size.width/2,y:visible.minY+22,width:size.width,height:size.height)
        let hud = StudioFloatingPanel(frame:rect,content:FilmTransportHUD(panel:state))
        if !stopping { hud.orderFrontRegardless() }
        defer { hud.remove() }
        try await movie.job.write(to:file) { [weak state] f in
            Task { @MainActor [weak state] in state?.fraction = f }
        }
        try await delivery.rendered(file,job:movie.job,after:options.after,reveal:!stopping)
    }

    func flush() async -> Bool {
        stopping = true
        recorder?.cancel()
        while recorder != nil { try? await Task.sleep(for:.milliseconds(45)) }
        for task in loads.values { task.cancel() }
        while let task = center.fileJobs.values.first { await task.value }
        guard await movies.flush() else { stopping = false;return false }
        return true
    }
    func resume() { stopping = false }
    func shutdown() {
        stopping = true
        for task in loads.values { task.cancel() }
        loads.removeAll()
        recorder?.cancel()
        movies.shutdown()
    }
}
