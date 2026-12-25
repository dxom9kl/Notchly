import AppKit
import UniformTypeIdentifiers

/// Data is stored outside UserDefaults and separately from the application
/// bundles. Only set IDs are part of a workspace. Editing a built-in preset
/// starts an editable copy and is one undo operation.
@MainActor
final class IconDesk {
    struct Snapshot {
        struct Selection: Equatable {
            let pack:UUID?
            let base:DockIcons
            let sync:Bool?
            let ghoul:Bool?
        }
        let shelf:IconShelf
        let assignments:[UUID:Selection]
        let legacy:[String:String]
        init(_ shelf:IconShelf,_ options:DockOptions) {
            self.shelf = shelf
            assignments = Dictionary(uniqueKeysWithValues:options.profiles.map {
                ($0.id,Selection(pack:$0.iconPack,base:$0.icons,sync:$0.synchronizeIcons,ghoul:$0.ghoulIcons))
            })
            legacy = options.customIcons
        }
    }
    private let disk:URL?
    private let queue = DispatchQueue(label:"Notchly.icon-shelf",qos:.utility)
    private var save:DispatchWorkItem?
    private var dirty = false
    private var stack:[Snapshot] = []
    private var keys:[String:String] = [:]
    private let images = NSCache<NSData,NSImage>()
    private(set) var shelf = IconShelf()
    private(set) var fault:String?
    /// The damaged file could not be put aside, so nothing may be written over it.
    private var locked = false
    /// Only what changes something in this workspace. The step may belong to another one.
    func canUndo(_ profile:DockProfile) -> Bool {
        guard let last = stack.last,let was = last.assignments[profile.id] else { return false }
        return was != .init(pack:profile.iconPack,base:profile.icons,sync:profile.synchronizeIcons,ghoul:profile.ghoulIcons)
            || last.shelf.pack(profile.iconPack) != shelf.pack(profile.iconPack) || last.shelf.packs.count != shelf.packs.count
    }

    static var support:URL? {
        guard let bundle = Bundle.main.bundleIdentifier,
              let app = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else { return nil }
        return app.appendingPathComponent(bundle,isDirectory:true).appendingPathComponent("IconPacks.plist")
    }
    init(disk:URL?) {
        self.disk = disk
        images.totalCostLimit = 16*1024*1024
        images.countLimit = 64
        if let disk {
            do { shelf = try IconShelf.load(disk) }
            catch {
                fault = IconError.invalid.localizedDescription
                let kept = disk.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).plist")
                locked = (try? FileManager.default.moveItem(at:disk,to:kept)) == nil
            }
        }
    }
    func key(_ path:String,app:NSRunningApplication? = nil) -> String {
        if let ready = keys[path] { return ready }
        let bundle = app?.bundleIdentifier ?? Bundle(path:path)?.bundleIdentifier
        let name = IconPack.identifier(path:path,bundle:bundle)
        keys[path] = name
        return name
    }
    func stamp(_ path:String,profile:DockProfile,app:NSRunningApplication? = nil) -> IconStamp? {
        guard profile.theme != .ghoul || !profile.matchesTheme else { return nil }
        guard let pack = shelf.pack(profile.iconPack),!pack.stamps.isEmpty else { return nil }
        return pack.stamps[key(path,app:app)]
    }
    func photo(_ stamp:IconStamp?) -> NSImage? {
        guard stamp?.mark == .picture,let data = stamp?.picture else { return nil }
        if let icon = images.object(forKey:data as NSData) { return icon }
        guard let cg = IconPhoto.raster(data) else { return nil }
        let image = NSImage(cgImage:cg,size:.init(width:128,height:128))
        images.setObject(image,forKey:data as NSData,cost:cg.width*cg.height*4)
        return image
    }
    func edit(_ store:DockStore,profile:UUID? = nil,combine:Bool = false,
              _ apply:(inout IconShelf,inout DockProfile) throws -> Void) {
        let id = profile ?? store.options.selected
        guard let position = store.options.profiles.firstIndex(where:{ $0.id == id }) else { return }
        var options = store.options,next = shelf
        do {
            try apply(&next,&options.profiles[position])
            guard next.valid else { throw IconError.invalid }
            accept(store,next,options,combine:combine)
        } catch { store.notify(error.localizedDescription) }
    }
    func change(_ stamp:IconStamp?,path:String,store:DockStore,profile:UUID? = nil,combine:Bool = false) {
        let key = key(path)
        edit(store,profile:profile,combine:combine) { next,space in try next.change(stamp,for:key,in:&space) }
    }
    func reset(_ path:String,store:DockStore,profile:UUID) {
        guard let i = store.options.profiles.firstIndex(where:{ $0.id == profile }) else { return }
        var options = store.options,next = shelf
        do {
            try next.change(nil,for:key(path),in:&options.profiles[i])
            options.customIcons[path] = nil
            accept(store,next,options)
        } catch { store.notify(error.localizedDescription) }
    }
    func remove(_ id:UUID,store:DockStore) {
        var options = store.options,next = shelf
        next.remove(id,options:&options)
        accept(store,next,options)
    }
    func undo(_ store:DockStore) {
        guard let saved = stack.popLast() else { return }
        var options = store.options
        for i in options.profiles.indices {
            if let record = saved.assignments[options.profiles[i].id] {
                options.profiles[i].icons = record.base
                options.profiles[i].synchronizeIcons = record.sync
                options.profiles[i].ghoulIcons = record.ghoul
                options.profiles[i].iconPack = record.pack
            } else if saved.shelf.pack(options.profiles[i].iconPack) == nil {
                options.profiles[i].iconPack = nil
            }
        }
        options.customIcons = saved.legacy
        accept(store,saved.shelf,options,combine:true)
    }
    private func accept(_ store:DockStore,_ next:IconShelf,_ options:DockOptions,combine:Bool = false) {
        guard next != shelf || store.options != options else { return }
        if next != shelf,locked,let fault { store.notify(fault);return }
        if !combine {
            stack.append(.init(shelf,store.options))
            if stack.count > 18 { stack.removeFirst() }
        }
        if next != shelf {
            shelf = next
            dirty = true
            save?.cancel()
            let task = DispatchWorkItem { [weak self,weak store] in self?.enqueue(store) }
            save = task
            DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:task)
        }
        if store.options != options { store.options = options }
        store.appearanceChanged()
    }
    private func enqueue(_ store:DockStore?) {
        guard let disk,dirty else { return }
        dirty = false
        let snapshot = shelf
        queue.async { [weak self,weak store] in
            do { try snapshot.save(disk) }
            catch {
                DispatchQueue.main.async { [weak store,weak self] in
                    self?.dirty = true
                    store?.notify(IconError.failed.localizedDescription)
                }
            }
        }
    }
    func finish() {
        save?.cancel()
        enqueue(nil)
        queue.sync {}
    }
    func importSet(_ store:DockStore) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:IconPack.suffix) ?? .json]
        guard panel.runModal() == .OK,let url = panel.url else { return }
        install(url,store:store,confirm:false)
    }
    func install(_ url:URL,store:DockStore,confirm:Bool) {
        let id = store.options.selected
        Task {
            do {
                let pack = try await Task.detached(priority:.userInitiated) {
                    try IconPack.imported(IconPhoto.read(url,limit:IconPack.maxFile))
                }.value
                if confirm {
                    guard let space = store.options.profiles.first(where:{ $0.id == id }) else { return }
                    let ask = NSAlert()
                    ask.messageText = tr("Додати набір значків?","Add this icon set?","Добавить набор значков?")
                    ask.informativeText = pack.name + "  →  " + space.name
                    ask.addButton(withTitle:tr("Скасувати","Cancel"))
                    ask.addButton(withTitle:tr("Додати","Add"))
                    NSApp.activate(ignoringOtherApps:true)
                    guard ask.runModal() == .alertSecondButtonReturn else { return }
                }
                edit(store,profile:id) { shelf,space in try shelf.install(pack,profile:&space) }
            } catch { store.notify(IconError.invalid.localizedDescription) }
        }
    }
    func exportSet(_ pack:IconPack,store:DockStore) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension:IconPack.suffix) ?? .json]
        panel.nameFieldStringValue = pack.name.replacingOccurrences(of:"/",with:"-")+"."+IconPack.suffix
        guard panel.runModal() == .OK,let url = panel.url else { return }
        Task {
            do { try await Task.detached(priority:.userInitiated) { try pack.sharing().write(to:url,options:.atomic) }.value }
            catch { store.notify(IconError.failed.localizedDescription) }
        }
    }
    func pick(_ path:String,profile:UUID,store:DockStore) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png,.icns,.svg,.jpeg,.heic]
        picker.prompt = tr("Застосувати","Apply")
        NSApp.activate(ignoringOtherApps:true)
        guard picker.runModal() == .OK,let url = picker.url else { return }
        load(url,path:path,profile:profile,store:store)
    }
    func load(_ url:URL,path:String,profile:UUID,store:DockStore) {
        guard let current = store.options.profiles.first(where:{ $0.id == profile }) else { return }
        let before = stamp(path,profile:current)
        Task {
            do {
                let data = try await Task.detached(priority:.userInitiated) { try IconPhoto.load(url) }.value
                guard let space = store.options.profiles.first(where:{ $0.id == profile }),
                      space.iconPack == current.iconPack,space.icons == current.icons,stamp(path,profile:space) == before else { return }
                change(.init(mark:.picture,tile:.clear,shine:false,picture:data),path:path,store:store,profile:profile)
            } catch { store.notify((error as? IconError ?? .format).localizedDescription) }
        }
    }
}
