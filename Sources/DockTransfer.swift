import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Moving an entry is local to this process. Files and URLs remain usable
/// in Finder and other drop targets, without making a copy on the desktop.
@MainActor
enum DockTransfer {
    nonisolated static let local = UTType(exportedAs:"ua.obriy.notch.dock-item")
    nonisolated static var accepted: [UTType] { [local,.fileURL,.url] }
    private struct Mark: Codable { var id: UUID; var profile: UUID; var template:DockWidget?; var app:String? }
    static func template(_ widget:DockWidget,profile:UUID) -> NSItemProvider {
        provider(.widget(widget),profile:profile,template:widget)
    }
    static func provider(_ item: DockEntry, profile: UUID,template:DockWidget? = nil) -> NSItemProvider {
        // The Finder would copy the whole app to the place where its icon is dropped.
        let src = item.kind == .application ? NSItemProvider():item.url.map { NSItemProvider(object:$0 as NSURL) } ?? NSItemProvider()
        mark(src,.init(id:item.id,profile:profile,template:template))
        src.suggestedName = item.label
        return src
    }
    /// An app that only runs. Dropped in the Dock it stays there, dropped anywhere else nothing happens to it.
    static func running(_ path:String,app:NSRunningApplication?,profile:UUID) -> NSItemProvider {
        let home = app?.bundleIdentifier.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) }?.path
        let src = NSItemProvider()
        mark(src,.init(id:UUID(),profile:profile,app:home ?? path))
        return src
    }
    private static func mark(_ src:NSItemProvider,_ mark:Mark) {
        let data = try? JSONEncoder().encode(mark)
        src.registerDataRepresentation(forTypeIdentifier:local.identifier, visibility:.ownProcess) { copy in
            copy(data,nil)
            return nil
        }
    }

    static func receive(_ providers: [NSItemProvider], store: DockStore, profile: UUID,
                        before: UUID? = nil, handle: (([URL]) -> Void)? = nil) -> Bool {
        if let src = providers.first(where:{ $0.hasItemConformingToTypeIdentifier(local.identifier) }) {
            src.loadDataRepresentation(forTypeIdentifier:local.identifier) { data,_ in
                guard let data, let local = try? JSONDecoder().decode(Mark.self,from:data) else { return }
                Task { @MainActor in
                    if let widget = local.template {
                        store.changeProfile(profile) { _ = $0.add(.widget(widget),before:before) }
                    } else if let app = local.app {
                        store.changeProfile(profile) { _ = $0.add(.app(app),before:before) }
                    } else if profile == local.profile { store.changeProfile(profile) { $0.move(local.id,before:before) } }
                    else if var item = store.options.profiles.first(where:{ $0.id == local.profile })?.items.first(where:{ $0.id == local.id }) {
                        item.id = UUID()
                        store.changeProfile(profile) { $0.add(item,before:before) }
                    }
                }
            }
            return true
        }
        return urls(providers) { list in
            if let handle { handle(list) }
            else { store.drop(list, profile:profile,before:before) }
        }
    }
    /// Only the local representation is accepted. A Finder drop onto this
    /// target can never delete a file or a third-party item.
    static func remove(_ providers:[NSItemProvider],store:DockStore,profile:UUID) -> Bool {
        guard let provider = providers.first(where:{ $0.hasItemConformingToTypeIdentifier(local.identifier) }) else { return false }
        provider.loadDataRepresentation(forTypeIdentifier:local.identifier) { data,_ in
            guard let data,let item = try? JSONDecoder().decode(Mark.self,from:data),item.profile == profile,item.template == nil,item.app == nil else { return }
            Task { @MainActor in
                store.changeProfile(profile) { $0.items.removeAll(where:{ $0.id == item.id }) }
                if store.editing == item.id { store.editing = nil }
            }
        }
        return true
    }

    @discardableResult
    static func urls(_ providers: [NSItemProvider], deliver: @escaping ([URL]) -> Void) -> Bool {
        let matching = providers.filter { $0.canLoadObject(ofClass:NSURL.self) }
        guard !matching.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            for src in matching.prefix(256) {
                let url: URL? = await withCheckedContinuation { done in
                    src.loadObject(ofClass:NSURL.self) { object,_ in
                        done.resume(returning:(object as? NSURL) as URL?)
                    }
                }
                if let url { urls.append(url) }
            }
            if !urls.isEmpty { deliver(urls) }
        }
        return true
    }

    static func acceptFiles(_ urls:[URL], at slot:DockSlot, profile:UUID, hub:Hub) {
        let files = urls.filter(\.isFileURL)
        let store = hub.dock
        if slot.entry?.widget == .shelf { hub.shelf.add(files); return }
        if slot.entry?.widget == .airdrop,!files.isEmpty {
            hub.shelf.add(files)
            let paths = Set(files.map(\.path))
            hub.shelf.offerAirDrop(Set(hub.shelf.items.filter { paths.contains($0.path) }))
            return
        }
        if slot.entry?.widget == .links,files.isEmpty { for url in urls { hub.widgets.day.addLink(url) };return }
        if slot.role == .trash {
            guard !files.isEmpty else { return }
            let sheet = NSAlert()
            sheet.messageText = tr("Перемістити до Смітника?", "Move to Trash?")
            sheet.informativeText = files.prefix(5).map(\.lastPathComponent).joined(separator:"\n") + (files.count > 5 ? "\n+ \(files.count-5)" : "")
            sheet.addButton(withTitle:tr("Скасувати","Cancel"))
            sheet.addButton(withTitle:tr("Перемістити", "Move"))
            NSApp.activate(ignoringOtherApps:true)
            guard sheet.runModal() == .alertSecondButtonReturn else { return }
            NSWorkspace.shared.recycle(files) { moved,error in
                Task { @MainActor in
                    if error != nil { store.notify(tr("Перевір права доступу до файлів.", "Check file access.")) }
                    if !moved.isEmpty { store.trash.record(full:true) }
                }
            }
            return
        }
        if slot.entry?.kind == .group, let id = slot.entry?.id {
            store.edit(id,profile:profile) { item in
                for url in files where !item.members.contains(url.path) { item.members.append(url.path) }
            }
            return
        }
        if let app = slot.appPath, !files.isEmpty && !files.contains(where:{ $0.pathExtension.lowercased() == "app" }),
           !NSEvent.modifierFlags.contains(.option) {
            NSWorkspace.shared.open(files,withApplicationAt:URL(fileURLWithPath:app),configuration:.init()) { _,error in
                if error != nil { Task { @MainActor in store.notify(tr("Не вдалося відкрити файли.", "Could not open files.")) } }
            }
            return
        }
        store.drop(urls,profile:profile,before:slot.pinned ? slot.entry?.id:nil)
    }
}
