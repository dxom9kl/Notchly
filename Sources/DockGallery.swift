import SwiftUI

struct DockGallery: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    @ObservedObject private var local:LocalWidgets
    init(hub:Hub,store:DockStore,tab:Int = 1) {
        self.hub = hub
        self.store = store
        self.local = store.local
        self._mode = State(initialValue:tab)
    }
    @State private var groupFilter: DockGroup?
    @State private var search = ""
    @State private var hover: String?
    private var profile: DockProfile { store.options.active }
    @State private var mode = 1
    @Namespace private var tabs
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            DockAvailability(store:store,hub:hub)
            DesktopWidgetSettings(profile:profile)
            if !store.options.enabled {
                group { toggle(tr("Показувати Dock","Show Dock"),$store.options.enabled,
                               tr("Вибір збережеться навіть із прихованою панеллю.","Your choices are saved even when the panel is off.","Настройки сохраняются, даже если Dock выключен.")) }
            }
            HStack {
                HStack(spacing:2) {
                    tab(0,"star.fill",tr("У Dock","In Dock","В Dock"),profile.items.filter { $0.kind == .widget }.count)
                    tab(1,"square.grid.2x2.fill",tr("Вбудовані","Built-in"),DockWidget.allCases.count)
                    tab(2,"hammer.fill",tr("Власні","Custom","Свои"),local.list.count)
                }
                .padding(3).background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(SettingsPaint.line))
                Spacer()
                if store.options.profiles.count > 1 { WorkspacePicker(store:store) }
            }
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Пошук віджетів","Search widgets"),text:$search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.font(.system(size:13.5)).padding(.horizontal,12).frame(height:34)
                .background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(SettingsPaint.line))
            if mode == 1 {
                DockFlow {
                    pill(nil)
                    ForEach(DockGroup.allCases) { g in pill(g) }
                }
                if groupFilter == nil && search.isEmpty { folders }
            }
            if mode != 2 {
                builtIns
            }
            if mode != 1 {
                LocalWidgetsGallery(store:store,manager:local,query:search,pinned:mode == 0)
            }
        }
        .onAppear {
            if store.viewLocalWidgets { show(2); store.viewLocalWidgets = false }
        }
        .onChange(of:store.viewLocalWidgets) { _,requested in
            if requested { show(2);store.viewLocalWidgets = false }
        }
    }

    @ViewBuilder private var builtIns:some View {
        let items = mode == 0
            ? DockGalleryTile.inDock(profile,query:search)
            : DockGalleryTile.available(profile,group:groupFilter,query:search)
        if items.isEmpty && (mode == 1 || !profile.items.contains(where:{ $0.localID != nil })) {
            if !search.isEmpty { ContentUnavailableView.search(text:search) }
            else {
                Button(tr("Додати віджети…","Add widgets…","Добавить виджеты…")) { show(1) }
                    .frame(maxWidth:.infinity).padding(.vertical,26)
            }
        }
        if mode == 0 {
            if !items.isEmpty {
                VStack(alignment:.leading,spacing:12) {
                    caption(tr("Перетягни плитку на нове місце або натисни повзунки для налаштування.",
                               "Drag to reorder or click the sliders to configure a widget.",
                               "Перетащи плитку на новое место или нажми на ползунки для настройки."))
                    grid(items)
                }
            }
        } else {
            ForEach(DockGroup.allCases) { group in
                let list = items.filter { $0.widget.group == group }
                if !list.isEmpty {
                    VStack(alignment:.leading,spacing:12) {
                        caption(group.title)
                        grid(list)
                    }
                }
            }
        }
    }

    private func grid(_ items:[DockGalleryTile]) -> some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:180,maximum:260),spacing:12)],alignment:.leading,spacing:12) {
            ForEach(items) { tile in
                if mode == 0,let entry = tile.pinned {
                    card(tile)
                        .onDrag { DockTransfer.provider(entry,profile:profile.id) }
                        .onDrop(of:[DockTransfer.local],isTargeted:nil) { providers in
                            DockTransfer.receive(providers,store:store,profile:profile.id,before:entry.id)
                        }
                } else {
                    card(tile)
                        .onDrag { DockTransfer.template(tile.widget,profile:profile.id) }
                }
            }
        }
    }

    private func caption(_ text:String) -> some View {
        Text(text).font(.system(size:12.5,weight:.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal,4).accessibilityAddTraits(.isHeader)
    }
    private func show(_ value:Int) {
        groupFilter = nil; mode = value
    }
    private func tab(_ index:Int,_ glyph:String,_ name:String,_ count:Int) -> some View {
        let selected = index == mode
        return Button { withAnimation(reduce ? nil:.smooth(duration:0.2)) { show(index) } } label: {
            HStack(spacing:7) {
                Image(systemName:glyph).font(.system(size:11))
                Text(name)
                Text("\(count)").opacity(0.7)
            }.font(.system(size:12.5,weight:.semibold)).fixedSize().frame(height:28).padding(.horizontal,14)
                .foregroundStyle(selected ? Color.white:Color.primary.opacity(0.77))
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius:8).fill(SettingsPaint.accent).matchedGeometryEffect(id:"tab",in:tabs)
                    }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    private func pill(_ g:DockGroup?) -> some View {
        let chosen = groupFilter == g
        return Button { groupFilter = g } label: {
            HStack(spacing:6) {
                if let g { Image(systemName:g.glyph).font(.system(size:11)) }
                Text(g?.title ?? tr("Усі","All"))
                Text("\(DockWidget.allCases.filter { g == nil || $0.group == g }.count)").opacity(0.6)
            }.font(.system(size:12,weight:.semibold))
                .fixedSize().padding(.horizontal,11).frame(height:28)
                .foregroundStyle(chosen ? Color.white:Color.primary.opacity(0.85))
                .background(chosen ? SettingsPaint.accent:SettingsPaint.group,in:Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected:[])
    }

    private var folders:some View {
        VStack(alignment:.leading,spacing:9) {
            caption(tr("Програми","Applications"))
            Button {
                let entry = DockEntry(kind:.group); store.add(entry); store.editing = entry.id
                hub.settingsPage = .dockSpaces
            } label: {
                HStack(spacing:14) {
                    groupIcon
                    VStack(alignment:.leading,spacing:4) {
                        Text(tr("Нова група програм","New app group")).font(.system(size:13.5,weight:.semibold))
                        Text(tr("Збери програми під одним значком і дай групі назву.",
                                "Keep several apps under one icon and give the group a name.",
                                "Собери несколько приложений под одним значком. Приложения и название ты выбираешь сам."))
                            .font(.system(size:11.5)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName:"plus.circle.fill").font(.system(size:18))
                }.padding(12).background(SettingsPaint.group,in:.rect(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(SettingsPaint.line))
            }.buttonStyle(.plain)
            caption(tr("Папки","Folders")).padding(.top,8)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:153,maximum:210),spacing:8)],alignment:.leading,spacing:8) {
                ForEach(Self.places,id:\.path) { url in folder(url) }
                Button { store.selectFiles() } label: {
                    Label(tr("Інші папки","Other folders"),systemImage:"folder.badge.plus")
                        .lineLimit(1).frame(maxWidth:.infinity,minHeight:48).background(SettingsPaint.group,in:.rect(cornerRadius:12))
                }.buttonStyle(.plain)
            }
        }
    }
    private static let places:[URL] = [
        FileManager.SearchPathDirectory.downloadsDirectory,.documentDirectory,.desktopDirectory,.picturesDirectory,.moviesDirectory,.musicDirectory
    ].compactMap { FileManager.default.urls(for:$0,in:.userDomainMask).first } + [FileManager.default.homeDirectoryForCurrentUser]
    private var groupIcon:some View {
        let icons = Array(store.slots(profile,catalog:hub.apps).filter { $0.appPath != nil }.compactMap(\.image).prefix(6))
        return LazyVGrid(columns:Array(repeating:GridItem(.fixed(13),spacing:1),count:3),spacing:1) {
            ForEach(icons.indices,id:\.self) { i in Image(nsImage:icons[i]).resizable().frame(width:13,height:13) }
        }.frame(width:54,height:54).background(.primary.opacity(0.14),in:.rect(cornerRadius:13))
    }
    private func folder(_ url:URL) -> some View {
        let pin = profile.items.first { $0.kind == .folder && $0.value == url.path }
        return Button {
            if let pin { store.changeProfile(profile.id) { $0.items.removeAll { $0.id == pin.id } } }
            else { store.add(.init(kind:.folder,value:url.path)) }
        } label: {
            HStack(spacing:8) {
                Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:27,height:27)
                Text(FileManager.default.displayName(atPath:url.path)).font(.system(size:12.5,weight:.semibold)).lineLimit(1)
                Spacer(minLength:1)
                Image(systemName:pin == nil ? "plus.circle.fill":"checkmark.circle.fill").foregroundStyle(pin == nil ? Color.primary:SettingsPaint.accent)
            }.padding(.horizontal,12).frame(height:48).background(SettingsPaint.group,in:.rect(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(SettingsPaint.line))
        }.buttonStyle(.plain)
    }

    private func configure(_ saved:DockEntry) {
        store.editing = saved.id
        hub.settingsPage = .dockSpaces
    }
    private func select(_ tile:DockGalleryTile) {
        if mode == 1,tile.count > 1 {
            search = tile.widget.id
            show(0)
        } else if let saved = tile.pinned {
            store.taken[profile.id.uuidString+tile.widget.id] = saved
            store.changeProfile(profile.id) { p in p.items.removeAll { $0.id == saved.id } }
            if store.editing == saved.id { store.editing = nil }
        } else { store.add(store.taken.removeValue(forKey:profile.id.uuidString+tile.widget.id) ?? .widget(tile.widget)) }
    }

    private func card(_ listing:DockGalleryTile) -> some View {
        let w = listing.widget, saved = listing.pinned, active = hover == listing.id
        let tile = saved ?? DockEntry.widget(w)
        let theme = profile.theme
        let live = active && !reduce && !store.batterySaver
        let size = CGSize(width:min(184,w.span*46),height:46)
        let several = listing.count > 1 && mode == 1
        let hint = several ? tr("Показати всі у Dock","Show all in Dock","Показать все в Dock") :
                  saved == nil ? tr("Додати до Dock","Add to Dock"):tr("Прибрати з Dock","Remove from Dock")
        let detail = mode == 0 ? listing.detail ?? tr("Типові параметри","Default settings","По умолчанию"):nil
        return Button { select(listing) } label: {
            DockChoice(label:listing.title,selected:saved != nil,hovered:active,subtitle:detail,height:69,space:7) {
                GeometryReader { geo in
                    DockWidgetTile(hub:hub,entry:tile,widget:w,theme:theme,size:size,live:live,sample:true)
                        .background {
                            DockCellSurface(theme:theme,active:false,hot:active,side:size.height,animated:live)
                        }
                        .padding(6)
                        .background {
                            DockSurface(theme:theme,backdrop:false,glass:.swatch).equatable().clipped()
                        }
                        .scaleEffect(min(1,geo.size.width/(size.width+12)))
                        .position(x:geo.size.width/2,y:geo.size.height/2)
                }
                .background { if theme.translucent { DockSampleBackground(stripes:false) } }
                .allowsHitTesting(false)
            }
        }.buttonStyle(DockPressStyle())
            .help(hint)
            .onHover { over in
                if over { hover = listing.id }
                else if hover == listing.id { hover = nil }
            }
            .accessibilityLabel([listing.title,detail].compactMap { $0 }.joined(separator:", "))
            .accessibilityHint(hint).accessibilityAddTraits(saved == nil ? []:.isSelected)
            .overlay(alignment:.topLeading) {
                if let saved,mode == 0 {
                    Button { configure(saved) } label: {
                        Image(systemName:"slider.horizontal.3")
                            .font(.system(size:11,weight:.semibold)).frame(width:24,height:24)
                            .background(.regularMaterial,in:Circle())
                    }.buttonStyle(.plain).padding(5)
                        .help(tr("Налаштувати","Configure")).accessibilityLabel(tr("Налаштувати","Configure"))
                } else if several {
                    Text("×\(listing.count)").font(.caption.bold()).padding(.horizontal,7).padding(.vertical,3)
                        .background(.regularMaterial,in:Capsule()).padding(6).allowsHitTesting(false)
                }
            }
            .contextMenu {
                PinWidgetAction(entry:tile,profile:profile)
                if let saved {
                    if several {
                        Button(hint) { select(listing) }
                    } else {
                        Button(tr("Налаштувати","Configure")) { configure(saved) }
                    }
                }
                Button(saved == nil ? tr("Додати до Dock","Add to Dock"):tr("Додати ще один","Add another")) {
                    store.add(.widget(w))
                }
            }
    }
}
