import SwiftUI
import AppKit

private extension DockTheme {
    var windowAccent:Color { bright ? foreground:accent }
}

struct WindowSwitcherView: View {
    @ObservedObject var state: WindowSelection
    let origin: UnitPoint
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    private var prefs: WindowPreferences { state.preferences }
    private var mode: WindowPresentation { prefs.presentation }
    private var list: [DesktopWindow] { state.nav.matches }
    private var index: Int { state.nav.position }
    private var animated: Bool { !reduce && prefs.motion != .instant }
    var body: some View {
        Group {
            if let opening = state.opening,mode == .dock {
                surface.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .modifier(DockExtrusion(opening:opening,theme:state.theme,reduced:!animated || prefs.motion == .fade,
                                            closing:state.leaving,progress:shown && (!state.leaving || !prefs.fly) ? 1:0))
                    .opacity(state.leaving && !prefs.fly ? 0:1)
            } else {
                separate
            }
        }
        .environment(\.dockPopupTheme,state.theme)
        .tint(state.theme.windowAccent)
        .onAppear {
            let entrance:Animation = state.opening == nil ? .spring(response:0.31,dampingFraction:0.83):.linear(duration:DockRise.duration)
            withAnimation(animated ? entrance:nil) { shown = true }
        }
        .animation(animated ? .spring(response:0.23,dampingFraction:0.84):nil,value:index)
    }
    private var surface:some View {
        VStack(spacing:12) {
            header
            Group {
                if list.isEmpty { Text(tr("Немає збігів","No matches")).foregroundStyle(.secondary) }
                else {
                    switch mode {
                    case .grid: grid
                    case .fan,.ribbon: cards
                    case .dock: dock
                    case .stage: stage
                    case .list: searchList
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            footer
        }
        .padding(17)
        .environment(\.colorScheme,state.theme.bright ? .light:.dark)
    }
    private var separate:some View {
        let corner:CGFloat = state.theme.pixel ? 9:24
        let inset:CGFloat = mode == .dock ? 10:3
        let source = state.panelFrame.map { DockLensSource.panel($0.insetBy(dx:inset,dy:inset)) }
        return surface
        .clipShape(RoundedRectangle(cornerRadius:corner,style:state.theme.optical ? .circular:.continuous))
        .background { DockCardFinish(theme:state.theme,corner:corner,source:source) }
        .overlay {
            if mode == .dock,let tip = state.tip {
                let arrow = DockCallout(fraction:tip,edge:state.tipEdge)
                let theme = state.theme
                DockCardMaterial(theme:theme,shape:arrow)
                    .overlay { DockCardRim(theme:theme,shape:arrow) }
                    .allowsHitTesting(false)
            }
        }
        .padding(inset)
        .scaleEffect(animated && !shown ? (mode == .dock ? 0.45:prefs.motion == .focus ? 0.88:1):state.leaving && prefs.fly ? 0.78:1,anchor:origin)
        .offset(y:animated && !shown && prefs.motion == .rise ? 38:0)
        .opacity(shown && !state.leaving ? 1:0)
    }
    private var header: some View {
        HStack(spacing:10) {
            Image(systemName:mode == .list ? "magnifyingglass":mode.glyph)
                .foregroundStyle(state.theme.windowAccent).font(.system(size:15))
            if mode == .list {
                Text(state.nav.search.isEmpty ? tr("Введи назву програми чи вікна","Type an app or window name"):state.nav.search)
                    .foregroundStyle(state.nav.search.isEmpty ? Color.secondary:Color.primary)
            } else { Text(state.nav.selection?.name ?? "").font(.system(size:15,weight:.semibold,design:.rounded)) }
            Spacer(minLength:8)
            Text("\(list.isEmpty ? 0:index+1) / \(list.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button(action:state.settings) { Image(systemName:"slider.horizontal.3") }.help(tr("Налаштувати","Configure"))
            Button(action:state.dismiss) { Image(systemName:"xmark.circle.fill").font(.title3).symbolRenderingMode(.hierarchical) }
        }.lineLimit(1).buttonStyle(.plain).padding(.horizontal,3)
    }

    private var footer: some View {
        HStack(spacing:12) {
            if let hint = state.hint { Text(hint).foregroundStyle(Color(dock:state.theme.bright ? 0x653508:0xffcb86)).lineLimit(1) }
            else {
                Text("← ↑ ↓ →").fontWeight(.semibold)
                Text("↩ " + tr("Відкрити","Open"))
                Text("esc " + tr("Скасувати","Cancel"))
            }
            Spacer(minLength:0)
            if let item = state.nav.selection {
                WindowControls(state:state,item:item,keyboard:true)
            }
        }.font(.system(size:11,weight:.medium)).foregroundStyle(.secondary).padding(.horizontal,3)
    }

    private var grid: some View {
        GeometryReader { g in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:3),spacing:10) {
                        ForEach(Array(list.enumerated()),id:\.element.id) { i,item in
                            tile(item,i).frame(height:max(108,(g.size.height-16)/2)).id(item.id)
                        }
                    }.padding(3)
                }.scrollIndicators(.hidden)
                    .onChange(of:state.nav.selection?.id,initial:true) { _,id in if let id { reader.scrollTo(id) } }
            }
        }
    }
    private var cards: some View {
        GeometryReader { g in
            let fan = mode == .fan
            ZStack {
                ForEach(state.nav.neighbors.compactMap { i -> (index:Int,item:DesktopWindow)? in
                    list.indices.contains(i) ? (i,list[i]):nil
                },id:\.item.id) { i,item in
                    if list.indices.contains(i) {
                        angledTile(item,i,area:g.size,fan:fan)
                    }
                }
            }.frame(width:g.size.width,height:g.size.height).clipped()
        }
    }
    private func angledTile(_ item:DesktopWindow,_ i:Int,area:CGSize,fan:Bool) -> some View {
        let distance = CGFloat(i-index)
        let steps = abs(distance)
        let width:CGFloat = min(area.width*(fan ? 0.40:0.352),area.height*1.50)
        let height:CGFloat = area.height*(fan ? 0.76:0.91)
        let scale:CGFloat = max(0.72,1-steps*(fan ? 0.095:0.164))
        let rotation:Double = fan ? Double(distance)*9:0
        let x:CGFloat = distance*width*(fan ? 0.32:0.95)
        let y:CGFloat = fan ? steps*11:0
        return tile(item,i)
            .frame(width:width,height:height)
            .scaleEffect(scale)
            .rotationEffect(.degrees(rotation),anchor:.bottom)
            .offset(x:x,y:y)
            .zIndex(3-Double(steps))
    }
    private var dock: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing:9) {
                    ForEach(Array(list.enumerated()),id:\.element.id) { i,item in
                        tile(item,i).frame(width:i == index ? 166:98,height:i == index ? 131:99).id(item.id)
                    }
                }.padding(.horizontal,5)
            }.scrollIndicators(.hidden).defaultScrollAnchor(.center)
                .onChange(of:state.nav.selection?.id,initial:true) { _,id in if let id { reader.scrollTo(id,anchor:.center) } }
        }
    }
    private var stage: some View {
        VStack(spacing:12) {
            if let item = state.nav.selection { tile(item,index).id(item.id) }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing:7) {
                        ForEach(Array(list.enumerated()),id:\.element.id) { i,item in
                            Button {
                                if i == index { state.choose(item) } else { state.nav.select(i) }
                            } label: {
                                WindowIcon(state:state,item:item,side:44).padding(5)
                                    .background(index == i ? state.theme.windowAccent.opacity(0.20):Color.primary.opacity(0.035),
                                                in:RoundedRectangle(cornerRadius:state.theme.pixel ? 6:14))
                            }.buttonStyle(DockPressStyle()).help(item.name).id(item.id)
                        }
                    }
                }.frame(height:57).scrollIndicators(.hidden).defaultScrollAnchor(.center)
                    .onChange(of:state.nav.selection?.id,initial:true) { _,id in if let id { reader.scrollTo(id,anchor:.center) } }
            }
        }
    }
    private var searchList: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing:6) {
                    ForEach(Array(list.enumerated()),id:\.element.id) { i,item in
                        Button { state.choose(item) } label: {
                            HStack(spacing:12) {
                                WindowIcon(state:state,item:item,side:37)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(item.name).font(.system(size:13,weight:.semibold))
                                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                }.lineLimit(1)
                                Spacer()
                                if i < 9 { Text("\(i+1)").padding(6).background(Color.primary.opacity(0.10),in:RoundedRectangle(cornerRadius:7)) }
                            }.padding(.horizontal,11).frame(height:52).contentShape(Rectangle())
                                .background(i == index ? state.theme.windowAccent.opacity(0.20):Color.primary.opacity(0.05),
                                            in:RoundedRectangle(cornerRadius:state.theme.pixel ? 6:13))
                        }.buttonStyle(.plain).id(item.id)
                    }
                }
            }.scrollIndicators(.hidden).onChange(of:state.nav.selection?.id,initial:true) { _,id in if let id { reader.scrollTo(id) } }
        }
    }

    private func tile(_ item:DesktopWindow,_ i:Int) -> some View {
        WindowCard(state:state,item:item,selected:index == i,images:state.images)
    }
}

struct WindowIcon: View {
    let state: WindowSelection
    let item: DesktopWindow
    let side: CGFloat
    var body: some View {
        DockAppArt(name:item.application,image:state.icons[item.pid],glyph:"macwindow",style:.original,side:side)
    }
}

struct WindowCard: View {
    let state: WindowSelection
    let item: DesktopWindow
    let selected: Bool
    @ObservedObject var images: WindowImages
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.dockPopupTheme) private var popupTheme
    var body: some View {
        let focus = state.preferences.emphasis
        let theme = popupTheme ?? state.theme
        let shape = RoundedRectangle(cornerRadius:theme.pixel ? 9:16,style:.continuous)
        let color = theme.windowAccent
        let stack = state.preferences.presentation == .fan || state.preferences.presentation == .ribbon
        Button { state.choose(item) } label: {
            VStack(alignment:.leading,spacing:7) {
                GeometryReader { g in
                    ZStack(alignment:.bottomLeading) {
                        if let number = item.number, let image = images.images[number] {
                            Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius:8,style:.continuous))
                                .shadow(color:.black.opacity(0.19),radius:5,y:2)
                                .frame(width:g.size.width,height:g.size.height)
                            WindowIcon(state:state,item:item,side:min(34,g.size.height*0.39)).offset(x:1,y:4)
                        } else {
                            WindowIcon(state:state,item:item,side:min(92,min(g.size.width,g.size.height)*0.83))
                                .shadow(color:.black.opacity(selected ? 0.21:0.09),radius:6,y:4)
                                .frame(width:g.size.width,height:g.size.height)
                        }
                    }
                }
                Text(item.name).font(.system(size:12,weight:.semibold)).lineLimit(1)
                if item.minimized || item.hidden { Text(item.status).foregroundStyle(.secondary).font(.caption2) }
            }
            .padding(11).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .background {
                if stack {
                    // Keep overlapping titles legible without a blur view per window.
                    shape.fill(LinearGradient(colors:theme.colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                        .overlay { if theme.scenic && !theme.bright { shape.fill(.black.opacity(0.46)) } }
                        .opacity(theme.translucent && !solid ? 0.86:1)
                        .shadow(color:.black.opacity(selected ? 0.31:0.19),radius:selected ? 13:7,y:5)
                }
                shape.fill(LinearGradient(colors:[Color.primary.opacity(0.058),Color.primary.opacity(0.016)],
                                          startPoint:.top,endPoint:.bottom))
                shape.fill(selected ? color.opacity(0.14):Color.primary.opacity(over ? 0.085:0.018))
            }
            .overlay(shape.strokeBorder(selected ? color.opacity(focus == .border ? 1:0.5):Color.primary.opacity(0.08),lineWidth:selected ? 2:1))
            .overlay(alignment:.topLeading) {
                if selected {
                    Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(theme.bright ? Color.white:Color.black,color)
                        .font(.system(size:15,weight:.semibold)).padding(7).accessibilityHidden(true)
                }
            }
            .shadow(color:color.opacity(focus == .glow && selected ? 0.62:0),radius:7)
            .scaleEffect(focus == .scale && !selected && !reduce ? 0.91:1)
            .contentShape(shape)
        }.buttonStyle(DockPressStyle())
            .accessibilityAddTraits(selected ? .isSelected:[])
            .overlay(alignment:.topTrailing) {
                if over {
                    WindowControls(state:state,item:item).padding(6)
                        .background { DockCardFinish(theme:theme,corner:theme.pixel ? 5:14) }
                        .padding(7)
                }
            }
            .onHover { over = $0 }
            .onAppear { images.load(item) }
            .onDisappear { images.release(item) }
            .accessibilityLabel(item.application+" "+item.name).help(item.name)
    }
}

struct WindowControls: View {
    let state: WindowSelection
    let item: DesktopWindow
    var keyboard = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing:keyboard ? 10:7) {
            if item.number != nil {
                control("W","xmark.circle.fill",tr("Закрити","Close"),scheme == .light ? Color(dock:0x9b2323):.red,.close)
                control("M",item.minimized ? "plus.circle.fill":"minus.circle.fill",
                        item.minimized ? tr("Відновити","Restore"):tr("Згорнути","Minimize"),
                        scheme == .light ? Color(dock:0x7d4700):.yellow,.minimize)
            }
            control("Q","power.circle.fill",tr("Вийти","Quit"),.primary,.quit)
        }.buttonStyle(.plain)
    }
    private func control(_ key:String,_ symbol:String,_ label:String,_ tint:Color,_ op:WindowSystem.Operation) -> some View {
        Button { state.perform(op,item) } label: {
            HStack(spacing:4) {
                Image(systemName:symbol).foregroundStyle(tint).font(.system(size:14))
                if keyboard { Text((state.preferences.presentation == .list ? "⇧":"")+key) }
            }.padding(1)
        }.help(label).accessibilityLabel(label+" "+item.name)
    }
}

struct WindowPeek: View {
    @ObservedObject var state: WindowSelection
    let app: NSRunningApplication
    @Environment(\.dockPopupTheme) private var popupTheme
    var body: some View {
        let theme = popupTheme ?? state.theme
        let glass = theme.translucent && !theme.bright
        let rowShape = RoundedRectangle(cornerRadius:12,style:.continuous)
        VStack(alignment:.leading,spacing:11) {
            DockPopoverTitle(title:app.localizedName ?? "",symbol:"macwindow",subtitle:state.hint ?? "\(state.nav.windows.count)",
                             configure:state.settings,close:state.dismiss)
            if state.nav.windows.isEmpty {
                DockAction(title:tr("Відкрити програму","Open app"),symbol:"arrow.up.forward.app") {
                    state.dismiss(); app.activate(options:[])
                }
            } else if state.images.enabled {
                ScrollView(.horizontal) {
                    LazyHStack(spacing:8) {
                        ForEach(state.nav.windows) { item in
                            WindowCard(state:state,item:item,selected:false,images:state.images).frame(width:190,height:172)
                        }
                    }
                }.scrollIndicators(.hidden)
            } else {
                ScrollView {
                    LazyVStack(spacing:4) {
                        ForEach(state.nav.windows) { item in
                            HStack {
                                Button { state.choose(item) } label: {
                                    HStack {
                                        WindowIcon(state:state,item:item,side:27)
                                        Text(item.name).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                WindowControls(state:state,item:item)
                            }.padding(.horizontal,8).frame(height:44)
                                .background(Color.primary.opacity(glass ? 0.055:0.06),in:rowShape)
                                .overlay { if glass { GlassRim(shape:rowShape,strength:0.30,line:0.8) } }
                        }
                    }
                }
            }
        }.padding(17)
    }
}
