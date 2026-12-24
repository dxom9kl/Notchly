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
            gradient
            Circle().fill(LinearGradient(colors:[Color.white.opacity(0.15),.clear],startPoint:.topLeading,endPoint:.bottom))
                .frame(width:320,height:320).offset(x:137,y:18)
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
            .clipShape(RoundedRectangle(cornerRadius:19,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(.white.opacity(0.12)))
            .onHover { over = $0 }.animation(reduce ? nil:.easeInOut(duration:0.22),value:theme)
    }
    private var samples: some View {
        GeometryReader { proxy in
            let s = store.slots(p,catalog:hub.apps).filter { !$0.divider }
            let count = max(1,Int((proxy.size.width-50)/50))
            let sample = Array(s.prefix(count))
            HStack(spacing:6) {
                ForEach(sample) { slot in
                    if slot.role == .workspace {
                        Image(systemName:p.symbol).font(.system(size:23,weight:.medium)).frame(width:44,height:44)
                    } else if let entry = slot.entry, let w = entry.widget {
                        DockWidgetTile(hub:hub,entry:entry,widget:w,theme:theme,size:CGSize(width:44,height:44),live:false,sample:true)
                            .frame(width:44,height:44)
                    } else {
                        DockAppArt(name:slot.name,image:slot.image,glyph:slot.glyph,
                                   style:originals ? .original:p.style(for:theme),side:44,foreground:theme.foreground)
                    }
                }
            }.padding(10).foregroundStyle(theme.foreground)
            .background { DockSurface(theme:theme,animate:over && !store.batterySaver,backdrop:false) }
            .shadow(color:.black.opacity(0.32),radius:7,y:5)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(height:75)
    }
}

struct DockWorkshop: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    @State private var originals = false
    @State private var history = [DockProfile]()
    @State private var hovered: DockIcons?
    private var profile: DockProfile { store.options.active }
    var body: some View {
        HStack {
            WorkspacePicker(store:store)
            Spacer()
            Text(tr("Утримуй для порівняння","Hold to compare"))
                .font(.system(size:12,weight:.medium)).foregroundStyle(originals ? .primary:.secondary)
                .padding(.horizontal,10).padding(.vertical,6)
                .background(.primary.opacity(0.065),in:Capsule())
                .gesture(DragGesture(minimumDistance:0).onChanged { _ in originals = true }.onEnded { _ in originals = false })
            Button { if let p = history.popLast(),p.id == profile.id {
                store.options.active.icons = p.icons
                store.options.active.synchronizeIcons = p.synchronizeIcons
            } } label: { Image(systemName:"arrow.uturn.backward") }.disabled(history.isEmpty).help(tr("Скасувати зміну","Undo style"))
        }
        DockHero(hub:hub,store:store,originals:originals)
        HStack {
            heading(tr("Стиль значків","Icon style","Стиль значков"))
            Spacer()
            Toggle(tr("За темою","Match theme","Вместе с темой"),isOn:Binding(
                get:{ profile.synchronizeIcons ?? (profile.icons == .original) },
                set:{ value in remember(); store.options.active.synchronizeIcons = value }
            )).toggleStyle(.switch).controlSize(.small)
        }
        LazyVGrid(columns:[GridItem(.adaptive(minimum:126,maximum:192),spacing:10)],spacing:11) {
            ForEach(DockIcons.allCases,id:\.self) { style in iconCell(style) }
        }
        .onChange(of:store.options.selected) { _,_ in history.removeAll() }
        .onDisappear { originals = false }
    }

    private func remember() {
        history.append(profile)
        if history.count > 16 { history.removeFirst() }
    }

    private func iconCell(_ style: DockIcons) -> some View {
        let selected = profile.style(for:profile.theme) == style && profile.synchronizeIcons == false
        let sample = store.slots(profile,catalog:hub.apps).filter { $0.appPath != nil }.prefix(3)
        return Button { if !selected { remember(); store.options.active.icons = style; store.options.active.synchronizeIcons = false } } label: {
            VStack(spacing:6) {
                HStack(spacing:-1) {
                    ForEach(Array(sample)) { item in
                        DockAppArt(name:item.name,image:item.image,glyph:item.glyph,style:style,side:36)
                    }
                    if sample.isEmpty { DockAppArt(name:"N",image:nil,glyph:"music.note",style:style,side:36) }
                }.frame(maxWidth:.infinity).padding(.vertical,8)
                    .background(Color(dock:0x252433),in:RoundedRectangle(cornerRadius:12))
                Text(style.title).font(.system(size:12,weight:selected ? .semibold:.regular))
            }.padding(5).background(.primary.opacity(hovered == style ? 0.085:0.035),in:RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.tint.opacity(selected ? 0.8:0),lineWidth:1.5))
        }.buttonStyle(DockPressStyle()).onHover { hovered = $0 ? style:nil }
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
    @ViewBuilder private var ornaments: some View {
        heading(tr("Поведінка теми","Theme behavior"))
        group {
            row(tr("Активні програми","Running apps")) {
                Picker("",selection:$store.options.marker) {
                    ForEach(DockMarker.allCases,id:\.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
            }
            divider
            row(tr("Колір індикатора","Indicator color")) {
                ForEach(["ffffff","66e9ce","66adff","c598ff","fd87a2","ffca6d"],id:\.self) { hex in
                    Button { store.options.tint = hex } label: {
                        Circle().fill(Color(dock:UInt32(hex,radix:16)!)).frame(width:17,height:17)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.27)))
                            .overlay { if store.options.tint == hex { Image(systemName:"checkmark").font(.system(size:10,weight:.bold)).foregroundStyle(.black) } }
                    }.buttonStyle(.plain).accessibilityLabel(hex)
                }
                Button(tr("Авто","Auto")) { store.options.tint = nil }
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
