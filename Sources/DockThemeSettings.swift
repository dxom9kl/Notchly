import SwiftUI
import AppKit

/// The preview and the real panel share materials, pet art, icon styles and
/// widgets. No simulated weather, messages, network or clipboard reads.
struct DockHero: View {
    let hub: Hub
    @ObservedObject var store: DockStore
    var originals = false
    var theme: DockTheme { store.previewing ?? store.options.active.theme }
    private var p: DockProfile { store.options.active }
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var gradient: LinearGradient {
        LinearGradient(colors:[Color(dock:0x191822),theme.colors.first!.opacity(0.63),Color(dock:0x292858)],
                       startPoint:.bottomLeading,endPoint:.topTrailing)
    }
    var body: some View {
        ZStack(alignment:.topLeading) {
            Color(dock:0x11162c)
            // The circle is bigger than the card. As a part of the stack it made everything as high as itself:
            // the title was cut off, and what nobody saw covered the buttons above.
            gradient.overlay(alignment:.topLeading) {
                Circle().fill(LinearGradient(colors:[Color.white.opacity(0.15),.clear],startPoint:.topLeading,endPoint:.bottom))
                    .frame(width:320,height:320).offset(x:137,y:18)
            }.allowsHitTesting(false)
            VStack(spacing:0) {
                HStack {
                    Image(systemName:p.symbol)
                    Text(p.name).font(.system(size:14,weight:.semibold,design:.rounded)).lineLimit(1)
                    Spacer()
                    Text(originals ? DockIcons.original.title:theme.label).font(.system(size:12,weight:.medium))
                        .padding(.horizontal,10).padding(.vertical,5).background(.white.opacity(0.12),in:Capsule())
                }.foregroundStyle(.white).padding(.horizontal,17).padding(.top,14)
                Spacer()
                samples
                Spacer()
            }
        }.frame(height:140)
            .clipShape(RoundedRectangle(cornerRadius:19,style:.continuous)).contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(.white.opacity(0.12)))
            .onHover { over = $0 }.animation(reduce ? nil:.easeInOut(duration:0.22),value:theme)
    }
    /// Wide widgets keep their width, so there is room for fewer of them.
    static func fitting(_ slots:[DockSlot],in width:CGFloat) -> [DockSlot] {
        var room = width
        return Array(slots.prefix { room -= 44*max(1,$0.width)+6; return room >= 0 })
    }
    private var samples: some View {
        GeometryReader { proxy in
            let s = store.slots(p,catalog:hub.apps,originals:originals).filter { !$0.divider }
            let sample = Self.fitting(s,in:proxy.size.width-(theme == .ghoul ? 166:50))
            HStack(spacing:6) {
                ForEach(sample) { slot in
                    if slot.role == .workspace {
                        Image(systemName:p.symbol).font(.system(size:23,weight:.medium)).frame(width:44,height:44)
                    } else if let entry = slot.entry, let w = entry.widget {
                        DockWidgetTile(hub:hub,entry:entry,widget:w,theme:theme,size:CGSize(width:44*max(1,slot.width),height:44),live:false,sample:true)
                            .frame(width:44*max(1,slot.width),height:44)
                    } else {
                        DockAppArt(name:slot.name,image:slot.image,glyph:slot.glyph,
                                   style:originals ? .original:p.style(for:theme),side:44,foreground:theme.foreground,stamp:theme == .ghoul && p.ghoulIcons != false ? nil:slot.stamp,appPath:slot.appPath)
                    }
                }
            }.padding(10).foregroundStyle(theme.plateInk)
            .background { DockSurface(theme:theme,animate:over && !store.batterySaver,backdrop:false,ghoulRoom:52) }
            .scaleEffect(theme == .ghoul ? 0.77:1)
            .offset(y:theme == .ghoul ? 16:0)
            .shadow(color:.black.opacity(0.32),radius:7,y:5)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(height:75)
    }
}

struct DockWorkshop: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    @State private var originals = false
    @State private var hovered: DockIcons?
    @State var page = 0
    @State var appPath:String?
    @State private var editingName = false
    @State private var rename = ""
    @State private var deleting:IconPack?
    @FocusState private var focus:Bool
    private var profile: DockProfile { store.options.active }
    private var current:IconPack? { profile.theme == .ghoul && profile.matchesTheme ? nil:store.icons.shelf.pack(profile.iconPack) }
    var body: some View {
        HStack {
            WorkspacePicker(store:store)
            Spacer()
            Text(tr("Утримуй для порівняння","Hold to compare"))
                .font(.system(size:12,weight:.medium)).foregroundStyle(originals ? .primary:.secondary)
                .padding(.horizontal,10).padding(.vertical,6)
                .background(.primary.opacity(0.065),in:Capsule())
                .gesture(DragGesture(minimumDistance:0).onChanged { _ in originals = true }.onEnded { _ in originals = false })
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { originals.toggle() }
            Button { store.icons.undo(store) } label: { Image(systemName:"arrow.uturn.backward") }
                .disabled(!store.icons.canUndo(profile)).help(tr("Скасувати зміну","Undo style"))
        }
        DockHero(hub:hub,store:store,originals:originals)
        HStack(spacing:10) {
            Picker("",selection:$page) {
                Text(tr("Набори","Sets","Наборы")).tag(0)
                Text(tr("Програми","Apps","Приложения")).tag(1)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:242,alignment:.leading)
            Spacer(minLength:8)
            if editingName,let pack = current {
                TextField("",text:$rename).focused($focus).frame(maxWidth:200).textFieldStyle(.roundedBorder)
                    .onSubmit { finish(pack) }.onExitCommand { editingName = false }
                Button(tr("Готово","Done")) { finish(pack) }
            } else {
                if let current {
                    Text(current.name).font(.system(size:12,weight:.medium)).lineLimit(1)
                        .onTapGesture(count:2) { start(current) }
                }
                options
            }
        }
        .onChange(of:profile.id) { _,_ in editingName = false;appPath = nil }
        .onChange(of:profile.iconPack) { _,_ in editingName = false }
        .onDisappear { originals = false }
        .alert(tr("Видалити набір?","Delete this icon pack?","Удалить набор значков?"),isPresented:.init(get:{deleting != nil},set:{if !$0 { deleting = nil }}),presenting:deleting) { item in
            Button(tr("Скасувати","Cancel"),role:.cancel) {}
            Button(tr("Видалити","Delete"),role:.destructive) { store.icons.remove(item.id,store:store) }
        } message: { item in
            Text(item.name+" · "+tr("Усі простори повернуться до базового стилю.","Workspaces using this set will return to its base style.","Все разделы с этим набором вернутся к базовому стилю."))
        }
        if let fault = store.message ?? store.icons.fault { Text(fault).font(.callout).foregroundStyle(.orange) }
        if page == 0 { sets }
        else { IconGrid(store:store,apps:hub.apps,selected:$appPath,originals:originals) }
    }
    private func start(_ pack:IconPack) {
        rename = pack.name;editingName = true
        DispatchQueue.main.async { focus = true }
    }
    private func finish(_ pack:IconPack) {
        editingName = false
        let title = IconPack.title(rename)
        guard !title.isEmpty,title != pack.name else { return }
        store.icons.edit(store) { shelf,_ in
            guard let i = shelf.packs.firstIndex(where:{ $0.id == pack.id }) else { return }
            let result = shelf.unique(title)
            shelf.packs[i].name = result
        }
    }
    private var options: some View {
        Menu {
            Button(tr("Новий набір","New icon pack","Новый набор")) {
                store.icons.edit(store) { shelf,p in try shelf.duplicate(&p,empty:true) }
                // Only after the field has closed for the change of the pack.
                if let current { DispatchQueue.main.async { start(current) } }
            }
            Button(tr("Дублювати","Duplicate","Создать копию")) {
                store.icons.edit(store) { shelf,p in try shelf.duplicate(&p) }
            }
            if let current {
                Button(tr("Перейменувати","Rename","Переименовать")) { start(current) }
                Button(tr("Видалити","Delete"),role:.destructive) { deleting = current }
            }
            Divider()
            Button(tr("Імпорт набору…","Import icon pack…","Импорт набора…")) { store.icons.importSet(store) }
            if let current {
                Button(tr("Експорт набору…","Export icon pack…","Экспорт набора…")) { store.icons.exportSet(current,store:store) }
            }
        } label: {
            Image(systemName:"ellipsis.circle").font(.system(size:17))
        }.menuStyle(.borderlessButton).frame(width:34)
            .help(tr("Керувати наборами","Manage sets","Управление наборами"))
    }

    @ViewBuilder private var sets:some View {
        let sample = Array(store.slots(profile,catalog:hub.apps,originals:true).filter { $0.appPath != nil }.prefix(3))
        if !store.icons.shelf.packs.isEmpty {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:126,maximum:192),spacing:10)],spacing:11) {
                ForEach(store.icons.shelf.packs) { set in iconCell(set.base,sample,set) }
            }
        }
        HStack {
            heading(tr("Стиль значків","Icon style","Стиль значков"))
            Spacer()
            Toggle(tr("За темою","Match theme","Вместе с темой"),isOn:Binding(
                get:{ profile.matchesTheme },
                set:{ value in store.icons.edit(store) { _,p in p.matchesTheme = value } }
            )).toggleStyle(.switch).controlSize(.small)
        }
        LazyVGrid(columns:[GridItem(.adaptive(minimum:126,maximum:192),spacing:10)],spacing:11) {
            ForEach(DockIcons.allCases,id:\.self) { style in iconCell(style,sample) }
            Button { store.icons.edit(store) { shelf,p in try shelf.duplicate(&p,empty:true) };page = 1 } label: {
                VStack(spacing:6) {
                    Image(systemName:"plus").font(.system(size:19,weight:.medium)).frame(height:52)
                    Text(tr("Новий набір","New icon pack","Новый набор")).font(.system(size:12))
                }.frame(maxWidth:.infinity).padding(5).contentShape(Rectangle())
                    .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.secondary.opacity(0.38),style:StrokeStyle(lineWidth:1,dash:[4,3])))
            }.buttonStyle(DockPressStyle()).foregroundStyle(.secondary)
        }
    }
    private func iconCell(_ style:DockIcons,_ sample:[DockSlot],_ pack:IconPack? = nil) -> some View {
        let selected = !(profile.theme == .ghoul && profile.matchesTheme) && (pack.map { $0.id == profile.iconPack } ?? (current == nil && profile.style(for:profile.theme) == style && !profile.matchesTheme))
        return Button {
            if !selected { store.icons.edit(store) { shelf,p in shelf.choose(pack,profile:&p,base:style) } }
        } label: {
            VStack(spacing:6) {
                HStack(spacing:-1) {
                    ForEach(sample) { item in
                        let stamp = item.appPath.flatMap { pack?.stamps[store.icons.key($0)] }
                        DockAppArt(name:item.name,image:store.icons.photo(stamp) ?? item.image,glyph:item.glyph,style:style,side:36,stamp:stamp,appPath:item.appPath)
                    }
                    if sample.isEmpty { DockAppArt(name:"N",image:nil,glyph:"music.note",style:style,side:36) }
                }.frame(maxWidth:.infinity).padding(.vertical,8)
                    .background(Color(dock:0x252433),in:RoundedRectangle(cornerRadius:12))
                Text(pack?.name ?? style.title).font(.system(size:12,weight:selected ? .semibold:.regular)).lineLimit(1)
            }.padding(5).background(.primary.opacity(hovered == style && pack == nil ? 0.085:0.035),in:RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.tint.opacity(selected ? 0.8:0),lineWidth:1.5))
        }.buttonStyle(DockPressStyle()).onHover { hovered = $0 ? style:nil }
            .simultaneousGesture(TapGesture(count:2).onEnded { if let pack { start(pack) } })
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
}

struct DockThemeSettings: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    @State private var mouseTheme:DockTheme?
    @State private var last:DockTheme?
    private var profile:DockProfile { store.options.active }
    var body:some View {
        VStack(alignment:.leading,spacing:26) {
            let sample = Array(store.slots(profile,catalog:hub.apps).filter { $0.appPath != nil && $0.image != nil }.prefix(3))
            choices(false,sample)
            choices(true,sample)
            HStack {
                WorkspacePicker(store:store)
                Spacer()
                if let last {
                    Button { let current = profile.theme; store.options.active.theme = last; self.last = current } label: {
                        Label(last.label,systemImage:"arrow.uturn.backward")
                    }
                }
                Button(SettingsPage.dockWorkshop.title) { hub.settingsPage = .dockWorkshop }
            }
            VStack(alignment:.leading,spacing:8) { ornaments }
        }
        .onChange(of:store.options.selected) { _,_ in last = nil; store.previewing = nil }
        .onDisappear { store.previewing = nil }
    }
    private func choices(_ scenic:Bool,_ slots:[DockSlot]) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(scenic ? tr("Імерсивні теми","Immersive themes"):tr("Класичні теми","Classic themes"))
                .font(.system(size:13,weight:.semibold)).padding(.leading,12)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns:[.init(.adaptive(minimum:176,maximum:230),spacing:10)],alignment:.leading,spacing:10) {
                ForEach(DockTheme.allCases.filter { $0.scenic == scenic }) { theme in
                    Button {
                        if profile.theme != theme { last = profile.theme; store.options.active.theme = theme }
                        store.previewing = nil
                    } label: {
                        DockChoice(label:theme.label,selected:profile.theme == theme,hovered:mouseTheme == theme) {
                            DockMiniature(theme:theme,items:slots,style:profile.style(for:theme),animated:mouseTheme == theme && !store.batterySaver)
                        }
                    }.buttonStyle(DockPressStyle())
                        .onHover { inside in
                            if inside { mouseTheme = theme; store.previewing = theme }
                            else if mouseTheme == theme { mouseTheme = nil; store.previewing = nil }
                        }
                        .accessibilityLabel(theme.label)
                        .accessibilityAddTraits(profile.theme == theme ? .isSelected:[])
                }
            }.padding(12).background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:10,style:.continuous))
        }
    }
    private var independent:Binding<Bool> {
        .init(get:{profile.marker != nil},set:{ on in
            store.changeProfile(profile.id) { item in
                item.marker = on ? store.options.marker:nil
                item.markerTint = on ? store.options.tint:nil
            }
        })
    }
    private var marker:Binding<DockMarker> {
        .init(get:{store.options.marker(in:profile)},set:{ value in
            if profile.marker == nil { store.options.marker = value }
            else { store.options.active.marker = value }
        })
    }
    private var tint:Binding<String?> {
        .init(get:{store.options.tint(in:profile)},set:{ value in
            if profile.marker == nil { store.options.tint = value }
            else { store.options.active.markerTint = value }
        })
    }
    @ViewBuilder private var ornaments: some View {
        heading(tr("Поведінка теми","Theme behavior"))
        group {
            toggle(tr("Окремий індикатор для цього простору","Customize markers in this workspace","Свои индикаторы для этого раздела"),independent)
            divider
            row(tr("Активні програми","Running apps")) {
                Picker("",selection:marker) {
                    ForEach(DockMarker.allCases,id:\.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
            }
            divider
            row(tr("Колір індикатора","Indicator color")) {
                ForEach(["ffffff","66e9ce","66adff","c598ff","fd87a2","ffca6d"],id:\.self) { hex in
                    Button { tint.wrappedValue = hex } label: {
                        Circle().fill(Color(dock:UInt32(hex,radix:16)!)).frame(width:17,height:17)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.27)))
                            .overlay { if tint.wrappedValue == hex { Image(systemName:"checkmark").font(.system(size:10,weight:.bold)).foregroundStyle(.black) } }
                    }.buttonStyle(.plain).accessibilityLabel(hex)
                }
                ColorPicker("",selection:Binding(get:{
                    tint.wrappedValue.flatMap { UInt32($0,radix:16) }.map(Color.init(dock:)) ?? profile.theme.accent
                },set:{ tint.wrappedValue = String(format:"%06x",StudioInk.hex($0)) }),supportsOpacity:false)
                .labelsHidden().accessibilityLabel(tr("Колір індикатора","Indicator color"))
                Button(tr("Авто","Auto")) { tint.wrappedValue = nil }
            }
            divider
            switch profile.theme {
            case .winter,.coffee:
                toggle(tr("Гірлянда","Lights","Гирлянда"),store.flagBinding("decor.garland",true),"")
                if profile.theme == .winter {
                    divider
                    toggle(tr("Сніг","Snow","Снег"),store.flagBinding("decor.snow",true),
                           tr("Натисни на фон Dock, щоб прибрати сніг.","Click the Dock background to clear the snow.","Нажми на фон Dock, чтобы убрать снег."))
                }
                divider
            case .sunset:
                toggle(tr("За місцевим часом","Follow local time","По местному времени"),store.flagBinding("decor.localTime",true),
                       tr("Освітлення змінюється від ранку до ночі.","The sky follows the time on this Mac.","Небо меняется вместе со временем на Mac."))
                divider
                row(tr("Колір заходу","Sunset color","Цвет заката")) {
                    ForEach(["ff528d","8657f3","ff9b36","71ebef"],id:\.self) { hex in
                        Button { store.options.preferences["decor.sunset"] = hex } label: {
                            Circle().fill(Color(dock:UInt32(hex,radix:16)!)).frame(width:18,height:18)
                                .overlay { if store.options.preferences["decor.sunset"] ?? "ff528d" == hex {
                                    Image(systemName:"checkmark").foregroundStyle(.white).font(.system(size:10,weight:.bold))
                                }}
                        }.buttonStyle(.plain).accessibilityLabel(hex)
                    }
                }
                divider
            case .rain:
                toggle(tr("Дощ","Rain","Дождь"),store.flagBinding("decor.rain",true),"")
                divider
                toggle(tr("Хмарочоси","Skyline","Небоскрёбы"),store.flagBinding("decor.skyline",true),
                       tr("Натисни на фон Dock, щоб вимкнути вогні.","Click the Dock background to switch the lights.","Нажми на фон Dock, чтобы погасить огни."))
                divider
            case .railway:
                toggle(tr("Потяг із програмами","App train","Поезд с приложениями"),store.flagBinding("decor.train",true),
                       tr("Вагони показують запущені програми.","Carriages hold your running apps.","В вагонах едут запущенные приложения."))
                divider
            case .reef:
                toggle(tr("Рибки","Fish","Рыбки"),store.flagBinding("decor.fish",true),
                       tr("Натисни на фон Dock, щоб погодувати рибок.","Click the Dock background to feed the fish.","Нажми на фон Dock, чтобы покормить рыбок."))
                divider
            default: EmptyView()
            }
            toggle(tr("Постійний рух","Always animate scenes"),store.flagBinding("liveScenes"),
                   tr("У вимкненому стані анімація оживає при наведенні.","When off, scenes come alive on hover."))
        }
    }
}
