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
                        DockCompanion(pet:store.options.pet.resolved(for:theme),symbol:p.symbol,side:44,moving:over && !store.batterySaver,hovered:over)
                    } else if let entry = slot.entry, let w = entry.widget {
                        DockWidgetTile(hub:hub,entry:entry,widget:w,theme:theme,size:CGSize(width:44,height:44),live:false,sample:true)
                            .frame(width:44,height:44)
                    } else {
                        DockAppArt(name:slot.name,image:slot.image,glyph:slot.glyph,
                                   style:originals ? .original:p.icons,side:44,foreground:theme.foreground)
                    }
                }
            }.padding(10).foregroundStyle(theme.foreground)
            .background { DockSurface(theme:theme,animate:over && !store.batterySaver,backdrop:false) }
            .shadow(color:.black.opacity(0.32),radius:7,y:5)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(height:75)
    }
}

struct DockThemeSettings: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    @State private var filter = 0
    @State private var originals = false
    @State private var history = [DockProfile]()
    @State private var mouseTheme: DockTheme?
    @State private var hovered: DockIcons?
    private var profile: DockProfile { store.options.active }
    private var themes: [DockTheme] { DockTheme.allCases.filter { filter == 0 || $0.scenic == (filter == 2) } }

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
                store.options.active.icons = p.icons; store.options.active.theme = p.theme
            } } label: { Image(systemName:"arrow.uturn.backward") }.disabled(history.isEmpty).help(tr("Скасувати зміну","Undo style"))
        }
        DockHero(hub:hub,store:store,originals:originals)
        HStack {
            heading(tr("Теми","Themes"))
            Spacer()
            Picker("",selection:$filter) {
                Text(tr("Усі 21","All 21")).tag(0)
                Text(tr("Матеріали","Materials")).tag(1)
                Text(tr("Живі","Scenes")).tag(2)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        LazyVGrid(columns:[GridItem(.adaptive(minimum:143,maximum:215),spacing:11)],spacing:12) {
            ForEach(themes) { theme in themeCell(theme) }
        }
        heading(tr("Стиль значків","Icon style"))
        LazyVGrid(columns:[GridItem(.adaptive(minimum:126,maximum:192),spacing:10)],spacing:11) {
            ForEach(DockIcons.allCases,id:\.self) { style in iconCell(style) }
        }
        ornaments
            .onChange(of:store.options.selected) { _,_ in history.removeAll() }
            .onDisappear { store.previewing = nil; originals = false }
    }

    private func remember() {
        history.append(profile)
        if history.count > 16 { history.removeFirst() }
    }

    private func themeCell(_ theme: DockTheme) -> some View {
        let current = theme == profile.theme
        let over = mouseTheme == theme
        return Button {
            guard !current else { return }
            remember()
            store.options.active.theme = theme
            store.previewing = nil
        } label: {
            VStack(alignment:.leading,spacing:6) {
                ZStack {
                    DockSurface(theme:theme,animate:over && !store.batterySaver,backdrop:false)
                    HStack(spacing:6) {
                        ForEach(["bolt.fill","music.note","folder.fill"],id:\.self) { sym in
                            Image(systemName:sym).font(.system(size:15,weight:.medium))
                                .frame(width:29,height:29).background(theme.foreground.opacity(0.13),in:RoundedRectangle(cornerRadius:8))
                        }
                    }.foregroundStyle(theme.foreground)
                }.frame(height:52)
                HStack {
                    Text(theme.label).font(.system(size:12,weight:current ? .semibold:.regular)).lineLimit(1)
                    Spacer(minLength:1)
                    if current { Image(systemName:"checkmark.circle.fill").foregroundStyle(.tint) }
                    else if theme.scenic { Image(systemName:"sparkles").foregroundStyle(.secondary).font(.caption) }
                }.padding(.horizontal,3)
            }.padding(6)
                .background(current ? Color.accentColor.opacity(0.09):.primary.opacity(over ? 0.09:0.03),in:RoundedRectangle(cornerRadius:17))
                .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(.tint.opacity(current ? 0.84:0),lineWidth:1.5))
        }.buttonStyle(DockPressStyle())
            .onHover { inside in
                if inside { mouseTheme = theme; store.previewing = theme }
                else if mouseTheme == theme { mouseTheme = nil; store.previewing = nil }
            }
    }

    private func iconCell(_ style: DockIcons) -> some View {
        let selected = profile.icons == style
        let sample = store.slots(profile,catalog:hub.apps).filter { $0.appPath != nil }.prefix(3)
        return Button { if !selected { remember(); store.options.active.icons = style } } label: {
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
    @ViewBuilder private var ornaments: some View {
        heading(tr("Поведінка теми","Theme behavior"))
        group {
            row(tr("Вікна віджетів","Widget popovers")) {
                Picker("",selection:$store.options.popover) {
                    ForEach(DockPopupStyle.allCases,id:\.self) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            divider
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
            row(tr("Персонаж","Companion")) {
                Picker("",selection:$store.options.pet) {
                    ForEach(DockPet.allCases,id:\.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
            }
            divider
            toggle(tr("Постійний рух","Always animate scenes"),store.flagBinding("liveScenes"),
                   tr("У вимкненому стані анімація оживає при наведенні.","When off, scenes come alive on hover."))
        }
    }
}
