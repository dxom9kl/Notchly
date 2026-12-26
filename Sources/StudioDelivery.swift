import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class StudioSaveSelection:ObservableObject {
    @Published var format:StudioFormat
    @Published var quality:Double
    @Published var standard:Bool
    weak var panel:NSSavePanel?
    init(_ options:StudioOptions) {
        format = options.format;quality = options.quality;standard = options.standard
    }
    func update() {
        guard let panel else { return }
        let name = panel.nameFieldStringValue
        let stem = (name as NSString).deletingPathExtension
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = stem+"."+format.ext
    }
}

private struct StudioSaveOptions:View {
    @ObservedObject var state:StudioSaveSelection
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Picker(tr("Формат","Format","Формат"),selection:$state.format) {
                    ForEach(StudioFormat.allCases.filter(\.supported)) { format in Text(format.title).tag(format) }
                }.frame(width:155)
                Toggle(tr("Звичайний розмір","Standard size","Обычный размер"),isOn:$state.standard)
            }
            HStack {
                Text(tr("Якість","Quality","Качество"))
                Slider(value:$state.quality,in:0.05...1)
                Text("\(Int((state.quality*100).rounded()))%").monospacedDigit()
            }.disabled(state.format == .png)
        }.controlSize(.small).padding(12).onChange(of:state.format) { _,_ in state.update() }
    }
}

/// Cancellation can stop preparation, but never turn an already committed
/// save into a reported failure.
private func prepareStudioFile<T>(_ work:@escaping @Sendable () throws -> T) async throws -> T {
    try Task.checkCancellation()
    let job = Task.detached(priority:.userInitiated) {
        try Task.checkCancellation()
        return try work()
    }
    return try await withTaskCancellationHandler { try await job.value } onCancel:{ job.cancel() }
}

extension StudioCenter {
    private func stem(_ scene:StudioSnapshot,opened:Bool = false) -> String {
        let name = scene.name.trimmingCharacters(in:.whitespacesAndNewlines)
        // An opened file has a name already. The template would add one more date with every save.
        if opened,!name.isEmpty { return StudioNaming.base("{name}",name:name) }
        let size = scene.page.map.size,factor = options.standard ? max(1,scene.page.scale):1
        return StudioNaming.base(options.stillName,name:name.isEmpty ? tr("Знімок","Screenshot"):name,app:name,
                                size:.init(width:(size.width/factor).rounded(),height:(size.height/factor).rounded()),includeApp:options.showApp)
    }
    func save(_ window:StudioEditorWindow,thenClose:Bool = false,completion:@escaping (Bool)->Void = { _ in }) {
        let doc = window.doc
        guard !doc.busy else { completion(false);return }
        let scene = StudioSnapshot(doc),state = StudioSaveSelection(options)
        let panel = NSSavePanel()
        state.panel = panel
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [state.format.type]
        panel.nameFieldStringValue = stem(scene,opened:doc.originalURL != nil || window.record != nil)+"."+state.format.ext
        panel.directoryURL = folder()
        let view = NSHostingView(rootView:StudioSaveOptions(state:state))
        view.frame.size = CGSize(width:380,height:88)
        panel.accessoryView = view;panel.isExtensionHidden = false
        panel.beginSheetModal(for:window.window) { [weak self,weak window] answer in
            guard let self,let window,answer == .OK,let url = panel.url else { completion(false);return }
            var options = self.options
            options.format = state.format;options.quality = state.quality;options.standard = state.standard
            self.options = options
            self.write(scene,to:url,window:window,close:thenClose,completion:completion)
        }
    }
    func saveProject(_ editor:StudioEditorWindow) {
        guard !editor.doc.busy else { return }
        let doc = editor.doc,scene = StudioSnapshot(doc)
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension:StudioSnapshot.ext) { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = stem(scene,opened:doc.originalURL != nil || editor.record != nil)+"."+StudioSnapshot.ext
        if doc.isProject { panel.directoryURL = doc.originalURL?.deletingLastPathComponent() }
        panel.message = tr("У проєкті є вихідне зображення та всі шари. Для надсилання збережи звичайне зображення.",
                           "A project includes the original and every layer. Save a flat image for sharing.",
                           "Проект содержит исходник и все слои. Для отправки сохрани обычное изображение.")
        panel.beginSheetModal(for:editor.window) { [weak self] response in
            guard let self,response == .OK,let file = panel.url,!doc.busy else { return }
            doc.busy = true
            self.fileJobs[doc.id] = Task { @MainActor [weak self] in
                defer { doc.busy = false;self?.fileJobs[doc.id] = nil }
                do {
                    try await prepareStudioFile {
                        let bytes = try scene.archive()
                        try Task.checkCancellation()
                        try bytes.write(to:file,options:.atomic)
                    }
                    doc.originalURL = file;doc.saved(scene.page)
                    doc.note(file.lastPathComponent)
                } catch { self?.report(error,to:doc) }
            }
        }
    }
    func write(_ scene:StudioSnapshot,to url:URL,window:StudioEditorWindow,close:Bool = false,completion:@escaping (Bool)->Void = { _ in }) {
        let doc = window.doc,settings = options
        guard !doc.busy,fileJobs[doc.id] == nil else { completion(false);return }
        doc.busy = true
        fileJobs[doc.id] = Task { @MainActor [weak self] in
            var saved = false
            defer { doc.busy = false;self?.fileJobs[doc.id] = nil;completion(saved) }
            do {
                let result = try await prepareStudioFile {
                    let output = try scene.render(standard:settings.standard)
                        .preparingPNG(if:settings.format == .png && settings.limit != 0)
                    let bytes = try output.encode(settings.format,quality:settings.quality)
                    try Task.checkCancellation()
                    try bytes.write(to:url,options:.atomic)
                    return output
                }
                guard let self else { return }
                if !doc.isProject { doc.saved(scene.page) }
                doc.note(url.lastPathComponent)
                self.onSave(url)
                if settings.flag("thumb.show") { self.showPreview(scene,result.pixelsOnly,url) }
                if settings.copyPath { self.copyText(url.path) }
                await self.remember(scene,result,editor:window,file:url)
                saved = !doc.dirty
                if close,saved { window.close() }
            } catch { self?.report(error,to:doc) }
        }
    }
    func deliver(_ target:StudioEditorWindow,action:StudioAction) {
        let doc = target.doc
        guard !doc.busy else { return }
        let scene = StudioSnapshot(doc),settings = options
        doc.busy = true
        if action == .copy { deliveryCounter &+= 1 }
        let order = deliveryCounter
        fileJobs[doc.id] = Task { @MainActor [weak self] in
            defer { doc.busy = false;self?.fileJobs[doc.id] = nil }
            do {
                let (output,clip) = try await prepareStudioFile {
                    let result = try scene.render(standard:settings.standard).preparingPNG(if:action == .copy)
                    let value = action == .copy ? try result.clipboard(settings.format,quality:settings.quality,compatibility:settings.compatible):nil
                    return (result,value)
                }
                guard let self else { return }
                try Task.checkCancellation()
                if let clip,order == self.deliveryCounter {
                    let layers = doc.canPasteLayers
                    guard clip.place(on:self.pasteboard) else { throw StudioFailure.write }
                    if layers { doc.keepLayers() }
                    self.onCopy(clip.png)
                    if target.saves {
                        let dir = self.folder(),base = self.stem(scene),old = target.saved
                        let file = try await prepareStudioFile { () throws -> URL in
                            let bytes = try clip.types.first { $0.0 == settings.format.identifier }?.1
                                ?? output.encode(settings.format,quality:settings.quality)
                            if let old { try bytes.write(to:old,options:.atomic);return old }
                            return try StudioNaming.write(bytes,folder:dir,stem:base,ext:settings.format.ext)
                        }
                        target.saved = file;doc.saved(scene.page);self.onSave(file)
                    }
                    if settings.flag("thumb.show") { self.showPreview(scene,output.pixelsOnly,target.saved) }
                    doc.note(tr("Зображення скопійовано","Image copied","Изображение скопировано"))
                    if target.saves || settings.flag("history.copies") { await self.remember(scene,output,editor:target,file:target.saved) }
                    let dismiss = doc.expandCapture != nil && settings.flag("region.close",true)
                    if (settings.closeOnCopy || dismiss),doc.page == scene.page { target.close() }
                } else if action == .pin { self.pin(output.image) }
                else if action == .share {
                    self.share([NSImage(cgImage:output.image,size:output.image.studioSize)],id:doc.id,window:target.window)
                }
            } catch { self?.report(error,to:doc) }
        }
    }
    func remember(_ scene:StudioSnapshot,_ output:StudioOutput,editor:StudioEditorWindow? = nil,file:URL? = nil) async {
        guard options.limit != 0 else { return }
        // The search looks for the name that people know from the Finder.
        let name = file?.deletingPathExtension().lastPathComponent ?? scene.name
        let scene = StudioSnapshot(page:scene.page,source:scene.source,name:name,wasWindow:scene.wasWindow)
        do {
            let row = try await vault.store(scene,output:output,limit:options.limit,editable:options.editable,replacing:editor?.record)
            if let editor { editor.record = row?.id }
            if library != nil { reload() }
        } catch {
            let message = tr("Не вдалося оновити історію.","History could not be updated.","Не удалось обновить историю.")
            if let editor { editor.doc.note(message) } else { warning = message }
        }
    }
    func finish(_ scene:StudioSnapshot,save:Bool,copy:Bool,path:Bool = false) {
        if options.ask && save {
            let window = edit(scene)
            guard copy else { self.save(window);return }
            // One after the other: saving is refused while the picture is still being copied.
            deliver(window,action:.copy)
            let job = fileJobs[window.doc.id]
            Task { @MainActor [weak self,weak window] in
                await job?.value
                if let self,let window,documents[window.doc.id] != nil { self.save(window) }
            }
            return
        }
        let id = UUID(),dir = folder(),base = stem(scene),settings = options
        if copy { deliveryCounter &+= 1 }
        let order = deliveryCounter
        fileJobs[id] = Task { @MainActor [weak self] in
            defer { self?.fileJobs[id] = nil }
            do {
                let (result,clip) = try await prepareStudioFile {
                    let result = try scene.render(standard:settings.standard)
                        .preparingPNG(if:copy || (save && settings.format == .png && settings.limit != 0))
                    let clip = copy ? try result.clipboard(settings.format,quality:settings.quality,compatibility:settings.compatible):nil
                    return (result,clip)
                }
                guard let self else { return }
                try Task.checkCancellation()
                var copied = false
                if let clip,order == self.deliveryCounter {
                    copied = clip.place(on:self.pasteboard)
                    if copied { self.onCopy(clip.png) }
                    else if !save { throw StudioFailure.write }
                }
                guard save || copied else { return }
                var file:URL?
                if save {
                    file = try await prepareStudioFile {
                        let data = try clip?.types.first { $0.0 == settings.format.identifier }?.1
                            ?? result.encode(settings.format,quality:settings.quality)
                        return try StudioNaming.write(data,folder:dir,stem:base,ext:settings.format.ext)
                    }
                    if let file {
                        self.onSave(file)
                        if (settings.copyPath || path) && !copy { self.copyText(file.path) }
                    }
                }
                self.showPreview(scene,result.pixelsOnly,file)
                if file != nil || (copied && settings.flag("history.copies")) { await self.remember(scene,result,file:file) }
            } catch { self?.report(error) }
        }
    }
}
