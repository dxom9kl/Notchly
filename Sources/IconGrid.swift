import SwiftUI

struct IconGrid:SettingsPart {
    @ObservedObject var store:DockStore
    @ObservedObject var apps:AppCatalog
    @Binding var selected:String?
    let originals:Bool
    @State private var filter = 0
    @State private var query = ""
    @State private var refreshing = false
    private var profile:DockProfile { store.options.active }

    var body:some View {
        let cells = dockCells
        let found = entries(cells)
        HStack(spacing:10) {
            Picker("",selection:$filter) {
                Text(tr("У Dock","In Dock","В Dock")).tag(0)
                Text(tr("Усі","All","Все")).tag(1)
                Text(tr("Змінені","Changed","Изменённые")).tag(2)
            }.labelsHidden().pickerStyle(.segmented).frame(minWidth:242,maxWidth:302,alignment:.leading)
            HStack(spacing:5) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Пошук","Search","Поиск"),text:$query).textFieldStyle(.plain)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
            }.padding(.horizontal,9).frame(height:27).background(.primary.opacity(0.065),in:RoundedRectangle(cornerRadius:8))
            Button { refresh(found) } label: {
                Image(systemName:"arrow.clockwise")
            }.disabled(refreshing).help(tr("Оновити з Finder","Reload Finder artwork","Обновить значки из Finder"))
        }.onChange(of:filter) { _,mode in if mode != 0 { apps.prepare([]) } }
        if let selected,let entry = found.first(where:{ $0.id == selected }) {
            IconEditor(store:store,item:entry,original:source(entry,cells),originals:originals) { self.selected = nil }
                .id(selected)
        }
        if found.isEmpty {
            Text(filter == 2 && query.isEmpty ?
                 tr("Тут з’являться змінені значки.","Icons you edit will appear here.","Здесь появятся изменённые значки."):
                    tr("Програм не знайдено.","No matching applications.","Приложения не найдены."))
                .foregroundStyle(.secondary).font(.callout).frame(maxWidth:.infinity).padding(24)
        } else {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:78,maximum:121),spacing:8)],spacing:8) {
                ForEach(found) { app in
                    let stamp = store.icons.stamp(app.id,profile:profile)
                    let photo = originals ? nil:store.icons.photo(stamp)
                    Button { selected = selected == app.id ? nil:app.id } label: {
                        VStack(spacing:5) {
                            DockAppArt(name:app.name,image:photo ?? source(app,cells),glyph:"app.fill",
                                       style:originals ? .original:profile.style(for:profile.theme),side:46,
                                       foreground:.primary,stamp:originals ? nil:stamp,appPath:app.id)
                            Text(app.name).font(.system(size:11,weight:.medium)).lineLimit(1).truncationMode(.middle)
                        }.frame(maxWidth:.infinity).frame(height:85)
                            .background((selected == app.id ? Color.accentColor:Color.primary).opacity(selected == app.id ? 0.17:0.04),in:RoundedRectangle(cornerRadius:12))
                            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.tint.opacity(selected == app.id ? 0.74:0),lineWidth:1.5))
                            .overlay(alignment:.topTrailing) {
                                if stamp != nil { Circle().fill(.tint).frame(width:6,height:6).padding(7) }
                            }
                    }.buttonStyle(DockPressStyle()).help(app.name)
                        .contextMenu {
                            Button(tr("Змінити…","Change…")) { store.pickIcon(app.id) }
                            if stamp != nil {
                                Button(tr("Скинути","Reset")) { store.icons.reset(app.id,store:store,profile:profile.id) }
                            }
                        }
                }
            }
        }
    }
    private func source(_ entry:AppCatalog.Entry,_ cells:[DockSlot]) -> NSImage? {
        store.tiles.current(entry.id) ?? apps.icons[entry.id] ?? cells.first { $0.appPath == entry.id }?.image
    }
    private var dockCells:[DockSlot] {
        store.slots(profile,catalog:apps,originals:true).filter { $0.appPath != nil }
    }
    private func entries(_ slots:[DockSlot]) -> [AppCatalog.Entry] {
        var seen = Set<String>()
        var all = slots.compactMap { slot in slot.appPath.map { AppCatalog.Entry(id:$0,name:slot.name) } }
        if filter != 0 { all += apps.entries }
        return all.filter {
            seen.insert($0.id).inserted && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) &&
            (filter != 2 || store.icons.stamp($0.id,profile:profile) != nil)
        }
    }
    private func refresh(_ entries:[AppCatalog.Entry]) {
        refreshing = true
        Task {
            await apps.reloadArtwork(entries.map(\.id))
            refreshing = false
            store.appearanceChanged()
        }
    }
}

struct IconEditor:View {
    @ObservedObject var store:DockStore
    let item:AppCatalog.Entry
    let original:NSImage?
    let originals:Bool
    let close:()->Void
    @State private var targeted = false
    @State private var symbols = false
    @State private var changeDate:Date?
    @State private var changing:String?
    private var profile:DockProfile { store.options.active }
    private var saved:IconStamp? { store.icons.stamp(item.id,profile:profile) }
    private var value:IconStamp { saved ?? IconStamp(text:String(item.name.prefix(1)).uppercased()) }
    private let palette:[UInt32] = [0x302d3d,0x5657c7,0x4275cb,0x198884,0x688a42,0xd48724,0xd95448,0xcc5281,0x964eae,0xf4ebd7]
    private func set(_ stamp:IconStamp,_ field:String? = nil) {
        let group = field != nil && changing == field && changeDate.map { Date().timeIntervalSince($0) < 0.45 } == true && saved != nil
        store.icons.change(stamp,path:item.id,store:store,combine:group)
        changing = field
        changeDate = Date()
    }
    private func bind<T>(_ path:WritableKeyPath<IconStamp,T>) -> Binding<T> {
        .init(get:{ value[keyPath:path] },set:{ next in var v = value;v[keyPath:path] = next;set(v) })
    }
    private func color(_ key:WritableKeyPath<IconStamp,UInt32>,_ title:String) -> some View {
        ColorPicker(title,selection:Binding(get:{ Color(dock:value[keyPath:key]) },set:{ color in
            var stamp = value;stamp[keyPath:key] = StudioInk.hex(color);set(stamp,title)
        }),supportsOpacity:false).controlSize(.small)
    }
    private func choose(_ mark:IconStamp.Mark) {
        if mark == .picture { store.pickIcon(item.id);return }
        var next = value
        if next.mark == .picture,next.tile == .clear { next.tile = .rounded }
        next.picture = nil
        next.mark = mark
        set(next)
    }
    var body:some View {
        HStack(spacing:18) {
            artwork
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(item.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                    Spacer()
                    Button(tr("Скинути","Reset")) { store.icons.reset(item.id,store:store,profile:profile.id) }
                        .controlSize(.small).disabled(saved == nil && store.options.customIcons[item.id] == nil)
                    Button(action:close) { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
                choices
                if saved?.mark != .native { treatment }
            }
        }.padding(15).background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:15))
    }
    private var artwork:some View {
        Button { store.pickIcon(item.id) } label: {
            VStack(spacing:6) {
                DockAppArt(name:item.name,image:originals ? original:(store.icons.photo(saved) ?? original),
                           glyph:"app.fill",style:originals ? .original:profile.style(for:profile.theme),
                           side:84,foreground:.white,stamp:originals ? nil:saved,appPath:item.id)
                Text(tr("Вибрати файл","Choose file","Выбрать файл")).foregroundStyle(.white.opacity(0.85)).font(.caption)
            }.frame(width:114,height:135)
                .background(LinearGradient(colors:[Color(dock:0x353445),Color(dock:0x17171e)],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.tint,style:.init(lineWidth:targeted ? 2:0,dash:[4,2])))
        }.buttonStyle(DockPressStyle())
            .dropDestination(for:URL.self) { files,_ in
                guard files.count == 1,let url = files.first,url.isFileURL else { return false }
                store.icons.load(url,path:item.id,profile:profile.id,store:store)
                return true
            } isTargeted: { targeted = $0 }
    }
    private var choices:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:3) {
                ForEach(IconStamp.Mark.allCases,id:\.self) { mark in
                    Button { choose(mark) } label:{
                        Text(mark.name).font(.system(size:12,weight:.medium)).lineLimit(1).fixedSize()
                            .padding(.horizontal,8).padding(.vertical,5)
                            .background(.primary.opacity(saved?.mark == mark ? 0.16:0),in:RoundedRectangle(cornerRadius:6))
                    }.buttonStyle(.plain)
                }
            }.padding(3).background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
            Menu(saved?.mark.name ?? profile.icons.title) {
                ForEach(IconStamp.Mark.allCases,id:\.self) { mark in Button(mark.name) { choose(mark) } }
            }
        }
    }
    @ViewBuilder private var treatment:some View {
        HStack(spacing:9) {
            if value.mark == .letter {
                TextField("Aa",text:.init(get:{value.text},set:{ text in
                    var stamp = value;stamp.text = String(text.prefix(2));set(stamp,"text")
                })).textFieldStyle(.roundedBorder).frame(width:49)
            }
            if value.mark == .symbol {
                Button { symbols = true } label: { Image(systemName:value.symbol).frame(width:23) }
                    .popover(isPresented:$symbols) {
                        LazyVGrid(columns:Array(repeating:GridItem(.fixed(27)),count:8)) {
                            ForEach(IconStamp.symbols,id:\.self) { symbol in
                                Button { var s = value;s.symbol = symbol;set(s);symbols = false } label: {
                                    Image(systemName:symbol).frame(width:26,height:26)
                                }.buttonStyle(.plain)
                            }
                        }.padding(12)
                    }
            }
            Picker("",selection:bind(\.tile)) {
                ForEach(IconStamp.Tile.allCases,id:\.self) { tile in Image(systemName:tile.glyph).tag(tile) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Toggle(tr("Блиск","Gloss","Блик"),isOn:bind(\.shine)).disabled(value.tile == .clear)
            Toggle(tr("Край","Border","Контур"),isOn:bind(\.border))
        }.controlSize(.small)
        ViewThatFits(in:.horizontal) {
            HStack(spacing:12) { paletteButtons;pickers }.fixedSize()
            pickers
        }
    }
    private var paletteButtons:some View {
        HStack(spacing:6) {
            ForEach(palette,id:\.self) { shade in
                Button { var next = value;next.paper = shade;set(next) } label: {
                    Circle().fill(Color(dock:shade)).frame(width:17,height:17)
                        .overlay(Circle().stroke(.white.opacity(0.22),lineWidth:0.6))
                        .overlay(Circle().stroke(.primary.opacity(value.paper == shade ? 0.87:0),lineWidth:1.4).padding(-2))
                }.buttonStyle(.plain).accessibilityLabel(String(format:"#%06x",shade))
            }
        }.disabled(value.tile == .clear)
    }
    private var pickers:some View {
        HStack(spacing:10) {
            color(\.paper,tr("Фон","Fill","Фон")).disabled(value.tile == .clear)
            color(\.ink,tr("Знак","Mark","Знак"))
        }
    }
}
