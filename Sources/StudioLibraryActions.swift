import AppKit
import Quartz
import UniformTypeIdentifiers
import SwiftUI

private struct StudioQuickLook:NSViewRepresentable {
    let file:URL
    func makeNSView(context:Context) -> QLPreviewView {
        let view = QLPreviewView(frame:.init(x:0,y:0,width:720,height:510),style:.normal)!
        view.autostarts = false
        view.previewItem = file as NSURL
        return view
    }
    func updateNSView(_ view:QLPreviewView,context:Context) {}
    static func dismantleNSView(_ view:QLPreviewView,coordinator:()) { view.close() }
}

extension StudioCenter {
    func preview(_ file:URL) {
        guard FileManager.default.fileExists(atPath:file.path) else { note(StudioFailure.expired.localizedDescription);return }
        previewWindow?.close()
        previewWindow = Self.window(title:"Quick Look",preferred:.init(width:740,height:550),
                                    minimum:.init(width:360,height:260),content:StudioQuickLook(file:file))
        bring(previewWindow)
    }
    /// The original of a recording has no pointer, no camera and no edits, and it shows what they cover. Only the editor makes a film of it.
    func isOriginal(_ item:StudioRecord) -> Bool {
        item.external?.deletingLastPathComponent().standardizedFileURL ==
            vault.paths.root.appendingPathComponent("Movies/Recordings",isDirectory:true).standardizedFileURL
    }
    func openRecord(_ item:StudioRecord) {
        if item.kind != .photo,let file = item.external { openMovie(file);return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let scene = try await vault.open(item)
                self.edit(scene,record:item.id)
            } catch { self.report(error) }
        }
    }
    func flatRecord(_ item:StudioRecord,_ use:@escaping (CGImage)->Void) {
        let file = vault.paths.preview(item)
        Task { @MainActor [weak self] in
            guard let image = await Task.detached(priority:.userInitiated,operation:{ StudioRaster.image(file) }).value
            else { self?.report(StudioFailure.expired);return }
            use(image)
        }
    }
    func copyRecord(_ item:StudioRecord) {
        if let file = item.external {
            guard FileManager.default.fileExists(atPath:file.path) else { return report(StudioFailure.expired) }
            deliveryCounter &+= 1
            pasteboard.clearContents();pasteboard.writeObjects([file as NSURL]);return
        }
        let file = vault.paths.preview(item)
        deliveryCounter &+= 1
        let order = deliveryCounter
        Task { @MainActor [weak self,options] in
            do {
                let result = try await Task.detached(priority:.userInitiated) {
                    let snapshot = try StudioSnapshot.open(file)
                    let copy = StudioOutput(image:snapshot.source.image,scale:snapshot.page.scale)
                    return try copy.clipboard(options.format,quality:options.quality,compatibility:options.compatible)
                }.value
                guard let self,self.deliveryCounter == order else { return }
                if result.place(on:pasteboard) { onCopy(result.png) }
            } catch { self?.report(error) }
        }
    }
    func exportRecord(_ item:StudioRecord) {
        guard let file = vault.paths.image(item) else { return }
        let panel = NSSavePanel()
        let ext = file.pathExtension.lowercased()
        panel.nameFieldStringValue = StudioNaming.base("{name}",name:item.name)+"."+ext
        panel.allowedContentTypes = [UTType(filenameExtension:ext) ?? .data]
        panel.begin { [weak self] result in
            guard result == .OK,let target = panel.url,target.standardizedFileURL != file.standardizedFileURL else { return }
            Task { @MainActor in
                do {
                    try await Task.detached(priority:.userInitiated) {
                        try Data(contentsOf:file,options:.mappedIfSafe).write(to:target,options:.atomic)
                    }.value
                    if item.kind == .photo { self?.onSave(target) }
                } catch { self?.report(error) }
            }
        }
    }
    func clear(_ item:StudioRecord? = nil) {
        if library?.isVisible != true { show() }
        guard let library else { return }
        let alert = NSAlert()
        alert.messageText = item == nil ? StudioCommand.clear.title:tr("Прибрати з історії?","Remove from history?","Убрать из истории?")
        alert.informativeText = tr("Збережені окремо файли залишаться на диску. Локальні шари зі Студії буде видалено.",
                                   "Separate exports stay on disk. Studio's local copies and editable layers will be removed.",
                                   "Отдельно сохранённые файлы останутся на диске. Локальные копии и слои Студии будут удалены.")
        alert.addButton(withTitle:tr("Скасувати","Cancel"))
        alert.addButton(withTitle:tr("Видалити","Delete"))
        alert.beginSheetModal(for:library) { [weak self] answer in
            guard answer == .alertSecondButtonReturn,let self else { return }
            Task { @MainActor in
                do {
                    let gone = if let item { [item] } else { await self.vault.items() }
                    if let item { try await self.vault.remove(item.id) }
                    else { try await self.vault.clear();await self.vault.cleanOrphans(before:.distantFuture) }
                    // As the question says, nothing of a recording stays with Notchly.
                    for file in gone.filter(self.isOriginal).compactMap(\.external) {
                        for part in [file,file.deletingPathExtension().appendingPathExtension("camera.mov")] {
                            try? FileManager.default.trashItem(at:part,resultingItemURL:nil)
                        }
                    }
                    self.reload()
                } catch { self.report(error) }
            }
        }
    }
}
