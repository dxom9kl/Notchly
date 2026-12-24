import AppKit
import SwiftUI

extension DockStore {
    func openTrash() {
        if let url = URL(string:"trash://"), NSWorkspace.shared.open(url) { return }
        let fallback = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        if !NSWorkspace.shared.open(fallback) { notify(tr("Відкрий Смітник у Finder.", "Open Trash in Finder.")) }
    }
    func emptyTrash() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("Спорожнити Смітник?", "Empty the Trash?")
        alert.informativeText = tr("Finder остаточно видалить усі елементи зі Смітника. Цю дію не можна скасувати.",
                                  "Finder will permanently delete everything in the Trash. This cannot be undone.")
        alert.addButton(withTitle:tr("Скасувати","Cancel"))
        alert.addButton(withTitle:tr("Спорожнити","Empty Trash")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps:true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        var error: NSDictionary?
        NSAppleScript(source:"tell application id \"com.apple.finder\" to empty trash")?.executeAndReturnError(&error)
        if error == nil { trashFull = false }
        else { openTrash() }
    }
    func flagBinding(_ name: String,_ fallback: Bool = false) -> Binding<Bool> {
        Binding(get:{ self.options.flag(name,fallback) },set:{ self.options.setFlag(name,$0) })
    }
    func textBinding(_ name: String,_ fallback: String = "") -> Binding<String> {
        Binding(get:{ self.options.preferences[name] ?? fallback },set:{ self.options.preferences[name] = $0 })
    }
    func reset(_ page:SettingsPage) {
        switch page {
        case .dock:
            // Preserve workspaces, user data, visual styles and shortcut settings.
            var values = DockOptions()
            values.displays = options.displays
            values.agentDisplay = options.agentDisplay
            values.locations = options.locations
            values.profiles = options.profiles
            values.selected = options.selected
            values.enabled = options.enabled
            values.customIcons = options.customIcons
            values.preferences = options.preferences
            values.pet = options.pet
            values.marker = options.marker
            values.tint = options.tint
            values.popover = options.popover
            options = values
        case .dockThemes:
            let base = DockOptions()
            options.marker = base.marker
            options.tint = base.tint
            options.active.theme = base.active.theme
            options.preferences["liveScenes"] = nil
        case .dockDisplays:
            options.displays = .main; options.agentDisplay = nil; options.locations.removeAll()
        case .dockPets:
            options.pet = .automatic
        case .dockWorkshop:
            icons.edit(self) { _,space in space.icons = .original;space.synchronizeIcons = nil;space.iconPack = nil }
        case .dockMotion:
            options.popover = .liquid
            options.hoverDelay = DockOptions().hoverDelay
            for name in ["windows.minimize","windows.hover","windows.fly","windows.motion","windows.emphasis","windows.thumbnails"] {
                options.preferences.removeValue(forKey:name)
            }
        case .windows:
            let kept = ["windows.minimize","windows.hover","windows.fly","windows.motion","windows.emphasis","windows.thumbnails"]
            options.preferences = options.preferences.filter { !$0.key.hasPrefix("windows.") || kept.contains($0.key) }
        default: break
        }
    }
}

extension DockController {
    func activate(_ slot: DockSlot, at i: Int, in bar: DockBarState) {
        let spec = bar.layout, profile = spec.profile
        let close: () -> Void = { [weak self] in self?.popup.hide() }
        let configure: () -> Void = { [weak self] in
            self?.store.options.selected = profile.id
            self?.store.editing = slot.pinned ? slot.entry?.id:nil
            self?.openSettings(.dockSpaces)
        }
        switch slot.role {
        case .workspace,.separator:
            present(from:bar,at:i,size:CGSize(width:320,height:min(480,224+CGFloat(store.options.profiles.count*46)))) {
                DockWorkspaceMenu(store:store,profile:profile,screen:spec.screen,close:close)
            }
        case .more:
            present(from:bar,at:i,size:CGSize(width:350,height:min(482,124+CGFloat((spec.overflow.count+3)/4)*85))) {
                DockOverflowMenu(slots:spec.overflow,profile:profile,close:close) { [weak self,weak bar] item in
                    guard let self,let bar else { return }
                    popup.hide(immediate:true)
                    activate(item,at:i,in:bar)
                }
            }
        case .add:
            present(from:bar,at:i,size:CGSize(width:306,height:300)) {
                DockAddMenu(store:store,profile:profile,close:close)
            }
        case .trash:
            close()
            store.openTrash()
        case .finder,.running,.item:
            guard let entry = slot.entry else { return }
            switch entry.kind {
            case .divider: configure()
            case .application,.link,.file:
                if NSEvent.modifierFlags.contains(.control), let app = slot.app {
                    applicationWindows(bar,i,app,false)
                } else {
                    close()
                    store.open(entry,app:slot.app,fresh:NSEvent.modifierFlags.contains(.shift))
                }
            case .group,.folder:
                if entry.kind == .folder && !store.options.flag("folderPopup",true) {
                    close();store.open(entry);return
                }
                present(from:bar,at:i,size:.init(width:380,height:415)) {
                    DockFolderView(entry:entry,configure:configure,close:close)
                }
            case .widget:
                if let id = entry.localID {
                    let size = store.local.find(id)?.recipe.dimensions ?? CGSize(width:320,height:214)
                    present(from:bar,at:i,size:size) {
                        LocalWidgetPanel(manager:store.local,id:id,theme:profile.theme,
                                         configure:{ [weak self] in self?.store.viewLocalWidgets = true; self?.openSettings(.dockWidgets) },close:close)
                    }
                    if popup.showing { useWidget(entry) }
                    return
                }
                guard let w = entry.widget else { return }
                if w == .windows { popup.hide(immediate:true); store.toggleWindows(); return }
                if w == .picker { popup.hide(immediate:true); DockColorPicker.pick(hub.shots); return }
                let size = w == .terminal ? DockTerminal.size(store.options.preferences):w.popupSize
                present(from:bar,at:i,size:size) {
                    DockWidgetPanel(hub:hub,store:store,entry:entry,widget:w,profile:profile.id,configure:configure,close:close)
                }
                if popup.showing { useWidget(entry) }
            }
        }
    }
}

struct DockWorkspaceMenu: View {
    @ObservedObject var store: DockStore
    let profile: DockProfile
    let screen: String
    let close: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            DockPopoverTitle(title:tr("Простори","Workspaces"),symbol:"square.stack.3d.up.fill",subtitle:profile.name,configure:{
                store.options.selected = profile.id; store.displaySettings(.dockSpaces)
            },close:close)
            ScrollView {
                LazyVStack(spacing:6) {
                    ForEach(store.options.profiles) { p in
                        Button { close(); store.switchTo(p.id,on:screen) } label: {
                            HStack(spacing:10) {
                                Image(systemName:p.symbol).font(.system(size:16,weight:.medium)).frame(width:26)
                                Text(p.name).font(.system(size:13,weight:.semibold)).lineLimit(1)
                                Spacer(minLength:0)
                                if p.id == profile.id { Image(systemName:"checkmark.circle.fill") }
                                else { Text("\(p.items.count)").font(.caption).opacity(0.76) }
                            }.padding(.horizontal,12).frame(height:40)
                                .foregroundStyle(p.theme.foreground)
                                .background { DockSurface(theme:p.theme,backdrop:false) }
                        }.buttonStyle(DockPressStyle())
                    }
                }
            }
            Divider()
            HStack {
                Button { store.displaySettings(.dockThemes) } label: { Label(tr("Теми","Themes"),systemImage:"swatchpalette") }
                Spacer()
                Button { store.displaySettings(.dockWidgets) } label: { Label(tr("Віджети","Widgets"),systemImage:"square.grid.2x2") }
            }.buttonStyle(.borderless)
            Button { close(); store.toggleWindows() } label: {
                HStack { Label(tr("Перемикач вікон","Switch windows"),systemImage:"macwindow.on.rectangle")
                    Spacer(); Text("⌥ ⇥").foregroundStyle(.secondary) }
                    .padding(.horizontal,12).frame(height:36)
                    .background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
            }.buttonStyle(.plain)
        }.padding(17)
    }
}

struct DockAddMenu: View {
    let store: DockStore
    let profile: DockProfile
    let close: () -> Void
    var body: some View {
        VStack(spacing:6) {
            DockPopoverTitle(title:tr("Додати до Dock","Add to Dock"),symbol:"plus",subtitle:profile.name,close:close).padding(.bottom,8)
            DockAction(title:tr("Вибрати програми…","Pick apps…"),symbol:"app.badge.plus") {
                close(); store.selectFiles(profile:profile.id,onlyApps:true)
            }
            DockAction(title:tr("Файли та папки…","Files and folders…"),symbol:"folder.fill") {
                close(); store.selectFiles(profile:profile.id)
            }
            DockAction(title:tr("Галерея віджетів","Widget gallery"),symbol:"square.grid.2x2",detail:"80") {
                store.options.selected = profile.id; store.displaySettings(.dockWidgets)
            }
            DockAction(title:tr("Роздільник","Divider"),symbol:"rectangle.split.2x1") {
                store.add(.init(kind:.divider),profile:profile.id); close()
            }
            DockAction(title:tr("Редагувати Dock…","Edit Dock…"),symbol:"slider.horizontal.3") {
                store.options.selected = profile.id; store.settings()
            }
        }.padding(17)
    }
}

struct DockOverflowMenu: View {
    let slots: [DockSlot]
    let profile: DockProfile
    let close: () -> Void
    let action: (DockSlot) -> Void
    var body: some View {
        VStack(spacing:13) {
            DockPopoverTitle(title:tr("Ще в Dock","More in Dock"),symbol:"ellipsis",subtitle:profile.name,close:close)
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:4),spacing:10) {
                    ForEach(slots.filter { !$0.divider }) { slot in
                        Button { action(slot) } label: {
                            VStack(spacing:3) {
                                DockAppArt(name:slot.name,image:slot.image,glyph:slot.glyph,style:profile.style(for:profile.theme),side:45,stamp:slot.stamp)
                                Text(slot.name).font(.caption).lineLimit(1).frame(maxWidth:.infinity)
                            }.padding(.vertical,5).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:11))
                        }.buttonStyle(DockPressStyle()).help(slot.name)
                    }
                }
            }
        }.padding(17)
    }
}

struct DockFolderView: View {
    let entry: DockEntry
    let configure: () -> Void
    let close: () -> Void
    @State private var folder: URL?
    @State private var history: [URL?] = []
    @State private var children: [URL] = []
    @State private var search = ""
    @State private var failed = false
    @State private var ready = false
    @State private var grid = false

    private var files: [URL] { children.filter { search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search) } }
    private var path: URL? { folder ?? entry.url }
    var body: some View {
        VStack(spacing:12) {
            DockPopoverTitle(title:folder?.lastPathComponent ?? entry.label,symbol:entry.glyph,
                             subtitle:ready ? "\(children.count)":"…",configure:configure,close:close)
            HStack {
                Button { if let previous = history.popLast() { folder = previous } } label: { Image(systemName:"chevron.left") }
                    .disabled(history.isEmpty)
                TextField(tr("Знайти","Search"),text:$search).textFieldStyle(.roundedBorder)
                Button { grid.toggle() } label: { Image(systemName:grid ? "list.bullet":"square.grid.2x2") }
                    .help(tr("Змінити подання","Change view"))
            }
            if !ready { ProgressView().controlSize(.small).frame(maxHeight:.infinity) }
            else if failed || files.isEmpty {
                Text(failed ? tr("Немає доступу. Відкрий у Finder.", "Access unavailable. Open in Finder."):tr("Тут порожньо","No items"))
                    .foregroundStyle(.secondary).frame(maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:grid ? 72:284),spacing:6)],spacing:grid ? 10:3) {
                        ForEach(files,id:\.self) { url in
                            Button {
                                if url.hasDirectoryPath && url.pathExtension.lowercased() != "app" {
                                    history.append(folder); folder = url
                                } else { close(); NSWorkspace.shared.open(url) }
                            } label: {
                                DockFileCell(url:url,grid:grid)
                            }.buttonStyle(DockPressStyle()).onDrag { NSItemProvider(object:url as NSURL) }
                            .contextMenu {
                                Button(tr("Відкрити", "Open")) { close(); NSWorkspace.shared.open(url) }
                                Button(tr("Показати у Finder","Show in Finder")) { close(); NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                        }
                    }
                }
            }
            if let path {
                Divider()
                Button { close(); NSWorkspace.shared.open(path) } label: {
                    Label(tr("Відкрити у Finder","Open in Finder"),systemImage:"arrow.up.forward.app").frame(maxWidth:.infinity)
                }.buttonStyle(.borderless)
            }
        }.padding(17)
        .task(id:path) {
            let chosen = path, members = entry.members
            ready = false; failed = false; search = ""
            let next = await Task.detached(priority:.userInitiated) { () -> [URL]? in
                guard let chosen else { return members.map { URL(fileURLWithPath:$0) } }
                return (try? FileManager.default.contentsOfDirectory(at:chosen,includingPropertiesForKeys:[.isDirectoryKey],options:.skipsHiddenFiles))?.sorted {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
            }.value
            guard !Task.isCancelled else { return }
            failed = next == nil
            children = next ?? []
            ready = true
        }
    }
}

struct DockFileCell: View {
    let url: URL
    var grid = false
    @State private var icon: NSImage?
    @State private var over = false
    var body: some View {
        let layout = grid ? AnyLayout(VStackLayout(spacing:4)):AnyLayout(HStackLayout(spacing:9))
        layout {
            Group {
                if let icon { Image(nsImage:icon).resizable().scaledToFit() }
                else { Image(systemName:url.hasDirectoryPath ? "folder":"doc") }
            }.frame(width:grid ? 40:22,height:grid ? 40:22)
            Text(url.lastPathComponent).font(.system(size:grid ? 10:12)).lineLimit(1).truncationMode(.middle)
            if !grid {
                Spacer()
                if url.hasDirectoryPath { Image(systemName:"chevron.right").foregroundStyle(.tertiary) }
            }
        }.padding(.horizontal,6).frame(maxWidth:.infinity).frame(height:grid ? 68:31)
            .contentShape(Rectangle()).background(.white.opacity(over ? 0.13:0.036),in:RoundedRectangle(cornerRadius:9))
            .onHover { over = $0 }.help(url.lastPathComponent)
            .task(id:url) {
                let path = url.path
                let image = await Task.detached(priority:.utility) { AppCatalog.picture(path) }.value
                if !Task.isCancelled { icon = image }
            }
    }
}
