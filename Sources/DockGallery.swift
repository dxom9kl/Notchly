import SwiftUI

struct DockGallery: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    @State private var groupFilter: DockGroup?
    @State private var search = ""
    @State private var onlyPinned = false
    @State private var hover: DockWidget?
    private var profile: DockProfile { store.options.active }
    private func item(_ w: DockWidget) -> DockEntry? { profile.items.first { $0.widget == w } }
    private var visible: [DockWidget] {
        DockWidget.allCases.filter { w in
            (groupFilter == nil || w.group == groupFilter) && (!onlyPinned || item(w) != nil) && w.matches(search)
        }
    }
    var body: some View {
        HStack(spacing:10) {
            WorkspacePicker(store:store)
            Spacer()
            Toggle(tr("У Dock","In Dock"),isOn:$onlyPinned).toggleStyle(.button)
            Picker("",selection:$groupFilter) {
                Text(tr("Усі категорії","All categories")).tag(DockGroup?.none)
                ForEach(DockGroup.allCases) { g in Text(g.title).tag(Optional(g)) }
            }.labelsHidden().fixedSize()
        }
        HStack {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(tr("Знайти віджет","Find a widget"),text:$search).textFieldStyle(.plain)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
            }
            Text("\(visible.count) / \(DockWidget.allCases.count)").font(.system(size:12,weight:.medium)).monospacedDigit().foregroundStyle(.secondary)
        }.padding(11).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:11))
        if !store.options.enabled {
            group { toggle(tr("Показувати Dock","Show Dock"),$store.options.enabled,
                           tr("Вибір збережеться навіть із прихованою панеллю.","Your choices are saved even when the panel is off.")) }
        }
        if groupFilter == nil && search.isEmpty || groupFilter == .paste {
            group {
                toggle(tr("Буфер обміну за ⌃ ⌥ V","Clipboard with ⌃ ⌥ V"),store.flagBinding("paste.keys"),
                       tr("Працює без віджета, навіть якщо Dock вимкнено.","Works without a widget, even with the Dock off."))
                if !store.utilityConflicts.isEmpty {
                    Text(tr("Зайняті клавіші","Unavailable shortcuts")+"  "+store.utilityConflicts.sorted().joined(separator:" · ")).foregroundStyle(.orange)
                        .padding(.bottom,9)
                }
            }
        }
        if visible.isEmpty {
            ContentUnavailableView.search(text:search)
        }
        let found = visible
        ForEach(DockGroup.allCases) { group in
            let children = found.filter { $0.group == group }
            if !children.isEmpty {
                heading(group.title)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:154,maximum:270),spacing:12)],spacing:12) {
                    ForEach(children) { w in card(w) }
                }
            }
        }
    }
    private func card(_ w: DockWidget) -> some View {
        let saved = item(w), theme = profile.theme, active = hover == w
        let tile = saved ?? DockEntry.widget(w)
        let size = CGSize(width:min(121,w.span*47),height:47)
        return VStack(spacing:8) {
            Button {
                if let saved { store.editing = saved.id; hub.settingsPage = .dock }
                else { store.add(tile) }
            } label: {
                ZStack {
                    DockSurface(theme:theme,animate:active && !store.batterySaver,backdrop:false)
                    DockWidgetTile(hub:hub,entry:tile,widget:w,theme:theme,size:size,live:active,sample:true)
                        .frame(width:size.width,height:size.height).foregroundStyle(theme.foreground)
                }.frame(height:74).contentShape(Rectangle())
            }.buttonStyle(DockPressStyle())
                .help(saved != nil ? tr("Налаштувати","Configure"):tr("Додати до Dock","Add to Dock"))
            HStack(spacing:5) {
                Text(w.label).font(.system(size:12,weight:.medium)).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                if saved != nil {
                    Menu {
                        Button(tr("Налаштувати","Configure")) { store.editing = saved?.id; hub.settingsPage = .dock }
                        Button(tr("Додати ще один","Add another")) { store.add(.widget(w)) }
                        Button(tr("Прибрати з Dock","Remove from Dock")) {
                            store.changeProfile(profile.id) { p in p.items.removeAll { $0.id == saved?.id } }
                        }
                    } label: { Image(systemName:"checkmark.circle.fill").foregroundStyle(.tint).font(.system(size:17)) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                } else {
                    Button { store.add(tile) } label: {
                        Image(systemName:"plus.circle.fill").font(.system(size:18)).symbolRenderingMode(.hierarchical)
                    }.buttonStyle(.plain).help(tr("Додати до Dock","Add to Dock"))
                }
            }.frame(height:28).padding(.horizontal,4)
        }.padding(7)
            .background(.primary.opacity(active ? 0.085:0.037),in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(.tint.opacity(saved == nil ? 0:0.65)))
            .onHover { hover = $0 ? w:nil }
    }
}
