import SwiftUI
import AppKit

struct DockBarView: View {
    @ObservedObject var state: DockBarState
    @ObservedObject var store: DockStore
    let hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var spec: DockLayout { state.layout }
    private var g: DockGeometry { spec.geometry }
    private var theme: DockTheme { spec.profile.theme }
    /// Icons, workspaces and themes change softly on battery power too. Only the scenes and the pet rest there.
    private var soft: Bool { !reduce && hub.options.behavior.animations }
    private var motion: Bool { soft && !store.batterySaver }
    private var focusPoint:CGFloat? { state.keyboardPoint ?? state.pointer }
    private var hovered: Int? { focusPoint.flatMap(g.hit) }
    private var animating: Bool { motion && state.shown && (state.pointer != nil || state.reaction > 0 || store.options.flag("liveScenes")) }

    var body: some View {
        TimelineView(.animation(paused:!state.gliding)) { time in
            let now = state.time(time.date)
            let pulls = state.swell.look(at:g,pointer:reduce ? nil:state.pointer,keyboard:reduce ? nil:state.keyboardPoint,now:now,softly:soft)
            row(pulls,state.swell.place,now).onChange(of:time.date) { state.frame() }
        }
    }

    private func row(_ pulls:[CGFloat],_ place:CGFloat?,_ now:TimeInterval) -> some View {
        let drawn = g.tiles(pulls,around:place)
        let box = g.box, o = spec.origin, v = g.edge.vertical, scenic = theme.scenic && theme != .ghoul
        // After a change the icons and both ends of the ground slide to their new places. Those count on the display, where the row stays in the middle.
        let base = v ? -box.maxY:box.minX, ids = spec.slots.map(\.id)
        let slides = state.shuffle.look(drawn.indices.map { (ids.indices.contains($0) ? ids[$0]:"\($0)",base+g.center($0)) }+[("<",base),(">",base+g.span)],
                                        size:g.unit,at:now,softly:soft)
        let tiles = drawn.indices.map { drawn[$0].moved(by:slides[$0]) }, reach = g.extent(drawn)
        let ground = (start:reach.start+slides[drawn.count],length:max(1,reach.length+slides[drawn.count+1]-slides[drawn.count]))
        let focused = hovered ?? spec.slots.firstIndex { $0.app?.processIdentifier == store.activePID }
        let position = focused.flatMap { tiles.indices.contains($0) ? (tiles[$0].center-ground.start)/ground.length:nil } ?? 0.5
        let tail = spec.slots.count > 1 ? (g.widths.last ?? 0)*(tiles.last?.scale ?? 1) + g.gap : 0
        return ZStack(alignment:.topLeading) {
            DockSurface(theme:theme,animate:animating,vertical:v,reaction:state.reaction,point:state.impact,
                        glass:spec.wallpaper,focus:scenic ? 0.5:position,orientation:g.edge,detached:scenic ? 0:tail,
                        decor:scenic ? DockDecor(spec.slots,state,store,animateBadges:motion):DockDecor(),
                        ghoulRoom:spec.ghoulRoom,
                        attachment:theme.translucent ? DockTrayAnchor(tray:box,edge:g.edge,start:ground.start):nil)
                .equatable()
                // A drawn scene is stretched, because drawing it for every width would make its trees and houses jump.
                .frame(width:v || scenic ? box.width:ground.length,height:v && !scenic ? ground.length:box.height)
                .scaleEffect(x:scenic && !v ? ground.length/box.width:1,y:scenic && v ? ground.length/box.height:1,anchor:.topLeading)
                .contentShape(Rectangle())
                .onTapGesture { p in state.react(at:v ? p.y/box.height:p.x/box.width) }
                .contextMenu { DockBaseMenu(store:store,profile:spec.profile.id,screen:spec.screen) }
                .onDrop(of:DockTransfer.accepted,isTargeted:nil) { providers in
                    DockTransfer.receive(providers,store:store,profile:spec.profile.id)
                }
                .offset(x:o.x+(v ? 0:ground.start),y:o.y+(v ? ground.start:0))
            ForEach(Array(spec.slots.enumerated()),id:\.element.id) { index,slot in
                if tiles.indices.contains(index) {
                    // The icon in the air leaves its place empty.
                    let away = state.carry?.slot == slot.id
                    tile(slot,index,tiles[index]).opacity(away ? 0:1).allowsHitTesting(!away)
                    if let app = slot.app { mark(app,tiles[index]).opacity(away ? 0:1) }
                }
            }
            // Everything below an icon, down to the edge of the display, clicks it. The icons grow away from there.
            let deep = g.pad+6
            Color.clear.contentShape(Rectangle()).frame(width:v ? deep:box.width,height:v ? box.height:deep)
                .onTapGesture { p in
                    let along = v ? p.y:p.x
                    if let i = g.hit(along),spec.slots.indices.contains(i) { state.owner?.activate(spec.slots[i],at:i,in:state) }
                    else { state.react(at:along/g.span) }
                }
                .contextMenu { DockBaseMenu(store:store,profile:spec.profile.id,screen:spec.screen) }
                .onDrop(of:DockTransfer.accepted,isTargeted:nil) { providers in
                    DockTransfer.receive(providers,store:store,profile:spec.profile.id)
                }
                .offset(x:g.edge == .left ? o.x-6:g.edge == .right ? o.x+box.width-g.pad:o.x,y:v ? o.y:o.y+box.height-g.pad)
                .accessibilityHidden(true)
            if state.mascot != .off && state.shown && !v {
                DockWalk(state:state,care:store.care,kind:state.mascot,store:store,motion:motion)
                    .frame(width:box.width,height:48).offset(x:o.x,y:o.y-48).zIndex(3)
            }
            if state.keyboardApp == nil,let i = hovered, spec.slots.indices.contains(i),tiles.indices.contains(i), !spec.slots[i].divider,
               store.options.showLabels, state.owner?.popup.showing != true {
                label(spec.slots[i].name,tiles[i])
            }
            if let message = store.message {
                label(message,.init(center:g.span/2,scale:1,lift:0),lines:2).id(message)
            }
        }
        .frame(width:spec.frame.width,height:spec.frame.height,alignment:.topLeading)
        .foregroundStyle(theme.foreground)
        .animation(soft ? .spring(response:0.39,dampingFraction:0.81):nil,value:spec.profile.id)
        .animation(soft ? .easeInOut(duration:0.25):nil,value:theme)
        .offset(x:state.shown || reduce || !g.edge.vertical ? 0:g.edge == .left ? -g.cross:g.cross,
                y:state.shown || reduce || g.edge.vertical ? 0:g.cross)
        .opacity(state.shown ? 1:0)
        .animation(reduce ? .easeOut(duration:0.09):state.shown ? .spring(response:0.32,dampingFraction:0.83):.easeIn(duration:0.2),value:state.shown)
    }

    private func label(_ text:String, _ tile:DockGeometry.Tile,lines:Int = 1) -> some View {
        let o = spec.origin, v = g.edge.vertical
        let maxWidth = v ? min(166,max(40,spec.frame.width-g.cross-12)):min(lines > 1 ? 380:224,spec.frame.width-8)
        let pos = min(spec.frame.width-maxWidth*0.5-2,max(maxWidth*0.5+2,o.x+tile.center))
        let x = v ? (g.edge == .left ? spec.frame.width-maxWidth/2-2:maxWidth/2+2):pos
        // Above the icon, whether it has grown, risen or both.
        let y = v ? o.y+tile.center:o.y-tile.lift-(tile.scale-1)*g.unit/2-16
        return Text(text).font(.system(size:12,weight:.medium)).foregroundStyle(CardInk())
            .lineLimit(lines > 1 && v ? 4:lines).truncationMode(.middle).multilineTextAlignment(.center)
            .padding(.horizontal,8).padding(.vertical,5)
            .fixedSize(horizontal:false,vertical:true)
            .environment(\.colorScheme,theme.bright ? .light:.dark)
            .background { DockCardFinish(theme:theme,corner:theme.pixel ? 5:9) }
            .frame(width:maxWidth,alignment:v ? (g.edge == .left ? .leading:.trailing):.center)
            .position(x:x,y:max(14,y)).allowsHitTesting(false).zIndex(4)
    }

    /// The mark of a running app belongs to the ground. It moves along with its icon, but it neither grows nor rises.
    private func mark(_ app:NSRunningApplication,_ t:DockGeometry.Tile) -> some View {
        let o = spec.origin,v = g.edge.vertical,away = g.unit*0.5+2.5
        let color = store.options.tint(in:spec.profile).flatMap { UInt32($0,radix:16) }.map(Color.init(dock:)) ?? theme.accent
        let across = g.cross/2+(g.edge == .left ? -away:away)
        return DockRunningMark(marker:store.options.marker(in:spec.profile),theme:theme,color:color,
                               windows:store.windowCounts[app.processIdentifier] ?? 1,
                               selected:app.processIdentifier == store.activePID,vertical:v)
            .position(x:o.x+(v ? across:t.center),y:o.y+(v ? t.center:across))
            .allowsHitTesting(false).zIndex(3).transition(.opacity)
    }

    private func tile(_ slot:DockSlot,_ index:Int,_ t:DockGeometry.Tile) -> some View {
        let o = spec.origin
        let across = g.cross/2 + (g.edge == .left ? t.lift:-t.lift)
        let v = g.edge.vertical
        let w = v ? g.unit:g.widths[index]
        let h = v ? g.widths[index]:g.unit
        return DockTileButton(state:state,store:store,hub:hub,slot:slot,index:index,
                              size:CGSize(width:w,height:h),hot:hovered == index,live:animating)
            .scaleEffect(t.scale * (theme == .dew && (hovered == index || (hovered == nil && slot.app?.processIdentifier == store.activePID)) ? 1.16:1))
            .position(x:o.x+(v ? across:t.center),y:o.y+(v ? t.center:across))
            .zIndex(hovered == index ? 2:1)
            .transition(.scale(scale:0.68).combined(with:.opacity))
    }
}

private struct DockTileButton: View {
    let state: DockBarState
    let store: DockStore
    let hub: Hub
    let slot: DockSlot
    let index: Int
    let size: CGSize
    let hot,live: Bool
    @State private var target = false
    private var spec: DockLayout { state.layout }
    private var g: DockGeometry { spec.geometry }
    private var theme: DockTheme { spec.profile.theme }
    private var u: CGFloat { g.unit }

    var body: some View {
        button.overlay(alignment:.trailing) {
            if let entry = slot.entry, max(size.width,size.height) >= u*1.77 {
                if entry.widget == .track || entry.widget == .player || entry.widget == .miniPlayer {
                    DockMediaControls(player:hub.player,size:size,playerKeys:entry.widget != .track)
                } else if size.width >= u*1.77 {
                    if entry.widget == .water || entry.widget == .glass {
                        shortcut(tr("Додати склянку","Add a glass","Добавить стакан"),width:u*0.81) { hub.widgets.day.water(1) }
                    } else if entry.widget == .focus || entry.widget == .waterTimer {
                        shortcut(tr("Пуск або пауза","Start or pause","Запуск или пауза"),width:u*0.91) {
                            hub.widgets.day.adjust(entry) { $0.toggle(Date()) }
                        }
                    }
                }
            }
        }
        .onDrop(of:DockTransfer.accepted,isTargeted:$target) { providers in
            if slot.role == .trash,providers.contains(where:{ $0.hasItemConformingToTypeIdentifier(DockTransfer.local.identifier) }) {
                // Dropping a Dock pin here only removes the pin.
                return DockTransfer.remove(providers,store:store,profile:spec.profile.id)
            }
            return DockTransfer.receive(providers,store:store,profile:spec.profile.id,before:slot.pinned ? slot.entry?.id:nil) {
                DockTransfer.acceptFiles($0,at:slot,profile:spec.profile.id,hub:hub)
            }
        }
        .contextMenu {
            DockSlotMenu(state:state,slot:slot,index:index,store:store)
        }
    }

    // Controls overlay the matching printed glyphs. They are siblings of
    // the tile's button, so they never also send the open-panel action.
    private func shortcut(_ title:String,width:CGFloat,_ act:@escaping ()->Void) -> some View {
        Button(action:act) { Color.clear.frame(width:width,height:u).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(title).help(title)
    }

    private var button: some View {
        Button {
            state.owner?.activate(slot,at:index,in:state)
        } label: {
            DockTileFace(spec:spec,hub:hub,store:store,slot:slot,size:size,hot:hot,live:live)
                .overlay { if target { RoundedRectangle(cornerRadius:u*0.24).strokeBorder(theme.accent,lineWidth:2) } }
                .overlay(alignment:.bottomTrailing) {
                    if let name = slot.entry?.browserBadge {
                        BrowserBadge(name:name,side:max(12,u*0.36)).allowsHitTesting(false)
                    }
                }
                .overlay(alignment:.topTrailing) {
                    if let app = slot.app, store.options.showBadges, let text = store.appBadges[app.processIdentifier], !text.isEmpty {
                        Text(text).foregroundStyle(.white).font(.system(size:max(9,u*0.2),weight:.bold))
                            .lineLimit(1).padding(.horizontal,4).frame(minWidth:15,minHeight:15)
                            .background(Color(dock:0xc92236),in:Capsule())
                            .overlay { Capsule().stroke(.white.opacity(0.85),lineWidth:0.7) }
                            .shadow(color:.black.opacity(0.45),radius:1.1,y:0.5)
                            .allowsHitTesting(false)
                    }
                }
                // The button itself reaches the middle of the gaps, so no click gets lost between two icons.
                .padding(g.gap/2).contentShape(Rectangle())
        }.buttonStyle(DockPressStyle()).accessibilityLabel(slot.name).padding(-g.gap/2)
    }
}

/// How a tile looks, without anything that reacts to the mouse. The icon in the air looks the same.
struct DockTileFace: View {
    let spec: DockLayout
    let hub: Hub
    let store: DockStore
    let slot: DockSlot
    let size: CGSize
    var hot = false, live = false
    private var g: DockGeometry { spec.geometry }
    var theme: DockTheme { spec.profile.theme }
    private var u: CGFloat { g.unit }
    private var selected: Bool { slot.app?.processIdentifier == store.activePID }
    /// Only an icon that leaves the ground throws a longer shadow. A growing one stands on it.
    private var lifted: Bool { hot && (g.hover == .wave || g.amplification == 0) }

    var body: some View {
        artwork.frame(width:size.width,height:size.height).background {
            if !slot.divider { DockCellSurface(theme:theme,active:selected,hot:hot,side:u,animated:live) }
        }
    }

    @ViewBuilder private var artwork: some View {
        if slot.divider {
            Capsule().fill(theme.plateInk.opacity(0.27))
                .frame(width:g.edge.vertical ? u*0.72:1.2,height:g.edge.vertical ? 1.2:u*0.72)
        } else if slot.role == .workspace {
            Image(systemName:slot.glyph).font(.system(size:u*0.52,weight:.medium))
        } else if let id = slot.entry?.localID {
            LocalWidgetTile(manager:store.local,id:id,theme:theme,vertical:g.edge.vertical)
                .allowsHitTesting(false)
        } else if let entry = slot.entry, let widget = entry.widget {
            DockWidgetTile(hub:hub,entry:entry,widget:widget,theme:theme,size:size,live:live)
        } else if slot.role == .trash && spec.profile.style(for:theme) == .ghoul {
            GhoulIcon(name:slot.name,path:nil,glyph:slot.glyph,image:slot.image,side:u)
        } else if slot.role == .trash,let icon = slot.image {
            Image(nsImage:icon).resizable().interpolation(.high).scaledToFit()
        } else if slot.role == .add || slot.role == .more || slot.role == .trash {
            Image(systemName:slot.glyph).symbolRenderingMode(.hierarchical)
                .font(.system(size:u*0.43,weight:.medium))
                .frame(width:u*0.84,height:u*0.84)
                .background(theme.foreground.opacity(hot ? 0.17:0.09),in:RoundedRectangle(cornerRadius:u*0.26))
        } else {
            DockAppArt(name:slot.name,image:slot.image,glyph:slot.glyph,style:spec.profile.style(for:theme),side:theme == .stereo || theme == .railway ? u*0.72:u,foreground:theme.foreground,stamp:slot.stamp,appPath:slot.appPath)
                .saturation(theme == .graphite && !selected && !hot ? 0.15:theme == .coffee ? 0.68:1)
                .shadow(color:.black.opacity(0.23),radius:lifted ? 4:1,y:lifted ? 3:1)
        }
    }
}

struct DockPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? 0.88:1)
            .opacity(configuration.isPressed ? 0.72:1)
            .animation(reduce ? nil:.spring(response:0.2,dampingFraction:0.72),value:configuration.isPressed)
    }
}

struct DockBaseMenu: View {
    @ObservedObject var store: DockStore
    let profile: UUID
    let screen: String
    var body: some View {
        Toggle(tr("Ховати автоматично","Automatically hide"),isOn:$store.options.autoHide)
        Menu(tr("Коли наводиш","On hover","При наведении")) {
            Picker("",selection:$store.options.hovering) {
                Text(tr("Вимкнено","Off")).tag(DockHover?.none)
                ForEach(DockHover.allCases,id:\.self) { Text($0.title).tag(Optional($0)) }
            }.pickerStyle(.inline).labelsHidden()
        }
        Menu(tr("Край екрана","Screen edge")) {
            ForEach(DockEdge.allCases,id:\.self) { side in
                Button {
                    if store.options.locations[screen]?.edge != nil { store.options.locations[screen]?.edge = side }
                    else { store.options.edge = side }
                } label: {
                    if side == (store.options.locations[screen]?.edge ?? store.options.edge) {
                        Label(side.title,systemImage:"checkmark")
                    } else { Text(side.title) }
                }
            }
        }
        Menu(tr("Ефект згортання","Minimize effect")) {
            if store.options.nativeMinimize {
                Button { store.displaySettings(.dock) } label: { Label("macOS",systemImage:"checkmark") }
            } else {
                Picker("",selection:store.textBinding("windows.minimize","system")) {
                    Text("macOS").tag("system")
                    Text(tr("Джин","Genie")).tag("genie")
                    Text(tr("М’який джин","Soft genie")).tag("softGenie")
                    Text(tr("Лійка","Funnel")).tag("funnel")
                    Text(tr("Масштаб","Scale")).tag("scale")
                }.pickerStyle(.inline).labelsHidden()
            }
        }
        Menu(tr("Дисплеї","Displays")) {
            Picker("",selection:Binding(get:{ store.options.displays },set:{ store.useDisplays($0) })) {
                ForEach(DockScreens.allCases,id:\.self) { d in Text(d.title).tag(d) }
            }.pickerStyle(.inline).labelsHidden()
        }
        Divider()
        if store.options.showRunning, !store.options.hiddenRunningApps.isEmpty {
            Menu(tr("Приховані значки","Hidden icons","Скрытые значки")) {
                let hidden = store.options.hiddenRunningApps.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
                ForEach(hidden,id:\.key) { item in
                    Button { store.options.hiddenRunningApps[item.key] = nil } label: {
                        Label(item.value,systemImage:"eye")
                    }
                }
            }
        }
        Menu(tr("Робочий простір", "Workspace")) {
            ForEach(store.options.profiles) { p in
                Button { store.switchTo(p.id,on:screen) } label: {
                    Label(p.name,systemImage:p.id == profile ? "checkmark":p.symbol)
                }
            }
        }
        Menu(tr("Додати до Dock", "Add to Dock")) {
            Button(tr("Програми…","Apps…")) { store.selectFiles(profile:profile,onlyApps:true) }
            Button(tr("Файли або папки…","Files or folders…")) { store.selectFiles(profile:profile) }
            Button(tr("Роздільник","Divider")) { store.add(.init(kind:.divider),profile:profile) }
            Button(tr("Віджети…","Widgets…")) { store.options.selected = profile; store.displaySettings(.dockWidgets) }
        }
        Button(tr("Улюбленці…","Pets…","Питомцы…")) { store.options.selected = profile;store.displaySettings(.dockPets) }
        Button(tr("Теми та значки…","Themes & icons…")) { store.options.selected = profile; store.displaySettings(.dockThemes) }
        Button(tr("Налаштувати Dock…","Configure Dock…")) { store.options.selected = profile; store.settings() }
    }
}

struct DockRunningActions: View {
    let store: DockStore
    let slot: DockSlot
    let app: NSRunningApplication
    var close: () -> Void = {}

    var body: some View {
        if app.dockCanQuit {
            if slot.role == .running {
                Button {
                    close()
                    store.options.setRunningIcon(false,key:app.dockRunningKey,name:slot.name)
                } label: {
                    Label(tr("Сховати значок у Dock","Hide icon in Dock","Скрыть значок в Dock"),systemImage:"eye.slash")
                }
            }
            Button { close(); store.quit(app) } label: {
                Label(tr("Вийти","Quit"),systemImage:"power")
            }
        }
        if NSEvent.modifierFlags.contains(.option) {
            Button(app.bundleIdentifier == "com.apple.finder" ? tr("Перезапустити Finder…","Relaunch Finder…","Перезапустить Finder…"):
                    tr("Завершити примусово…","Force Quit…","Завершить принудительно…"),role:.destructive) {
                close()
                store.confirmQuit(app)
            }
        }
    }
}

private struct DockSlotMenu: View {
    // SwiftUI builds a menu again only for something that it observes.
    @ObservedObject var state: DockBarState
    let slot: DockSlot
    let index: Int
    let store: DockStore
    private var profile: UUID { state.layout.profile.id }

    private func direct(_ action:Player.DockAction,to app:NSRunningApplication) {
        state.owner?.hub.player.direct(action,to:app) { [weak store] in
            store?.notify(tr("Команда недоступна","Control unavailable","Управление недоступно"))
        }
    }

    var body: some View {
        if let app = slot.app {
            if let player = state.owner?.hub.player,player.controls(app) {
                Button { direct(.previous,to:app) } label: { Label(tr("Попередня композиція","Previous track","Предыдущий трек"),systemImage:"backward.fill") }
                Button { direct(.toggle,to:app) } label: { Label(tr("Грати або призупинити","Play or pause","Пуск или пауза"),systemImage:"playpause.fill") }
                Button { direct(.next,to:app) } label: { Label(tr("Наступна композиція","Next track","Следующий трек"),systemImage:"forward.fill") }
                Divider()
            }
            Button(tr("Усі вікна","All windows")) { state.owner?.applicationWindows(state,index,app,false) }
            if app.isHidden { Button(tr("Показати", "Show")) { app.unhide(); app.activate() } }
            else { Button(tr("Сховати вікна","Hide windows","Скрыть окна")) { app.hide() } }
            DockRunningActions(store:store,slot:slot,app:app)
        }
        if let path = slot.appPath {
            if let browser = slot.entry,let url = browser.url,DockBrowser(app:url) != nil {
                Button(tr("Нове вікно","New window")) { store.open(browser,fresh:true) }
                Button(tr("Приватне вікно","Private window")) { store.open(browser,incognito:true) }
                if slot.pinned {
                    Button(tr("Профілі…","Browser profiles…","Профили браузера…")) {
                        store.options.selected = profile;store.editing = browser.id;store.displaySettings(.dockSpaces)
                    }
                }
            }
            Button(tr("Вибрати значок…","Choose icon…")) { store.pickIcon(path,profile:profile) }
            if slot.stamp != nil || store.options.customIcons[path] != nil {
                Button(tr("Стандартний значок","Default icon")) { store.icons.reset(path,store:store,profile:profile) }
            }
        }
        if slot.entry?.widget == .picker,let shots = state.owner?.hub.shots {
            Menu(tr("Формат кольору","Color format","Формат цвета")) {
                ForEach(SampleColorFormat.allCases,id:\.self) { mode in
                    Button { shots.colorFormat = mode } label: {
                        if shots.colorFormat == mode { Label(mode.rawValue,systemImage:"checkmark") }
                        else { Text(mode.rawValue) }
                    }
                }
            }
        }
        if let url = slot.entry?.url, url.isFileURL {
            Button(tr("Показати у Finder","Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            if slot.entry?.kind == .folder {
                Button(tr("Відкрити папку","Open folder")) { NSWorkspace.shared.open(url) }
            }
        }
        if slot.role == .trash {
            Button(tr("Відкрити Смітник","Open Trash")) { store.openTrash() }
            if store.options.flag("trash.status") {
                Button(tr("Оновити стан","Refresh status","Обновить состояние")) { store.trash.check(retry:true) }
            }
            Button(tr("Спорожнити Смітник…","Empty Trash…")) { store.emptyTrash() }
        }
        if slot.pinned, let entry = slot.entry {
            Divider()
            if entry.kind == .widget {
                PinWidgetAction(entry:entry,profile:state.layout.profile)
            }
            if entry.kind != .divider {
                Button(tr("Редагувати…","Edit…")) {
                    store.options.selected = profile; store.editing = entry.id; store.displaySettings(.dockSpaces)
                }
            }
            Button(tr("Прибрати з Dock", "Remove from Dock")) { store.changeProfile(profile) { $0.items.removeAll { $0.id == entry.id } } }
        } else if slot.role == .running, let entry = slot.entry {
            Button(tr("Залишити в Dock","Keep in Dock")) { store.keep(entry,app:slot.app,profile:profile) }
        }
        Divider()
        DockBaseMenu(store:store,profile:profile,screen:state.layout.screen)
    }
}

private struct DockMediaControls:View {
    @ObservedObject var player:Player
    let size:CGSize
    var unit:CGFloat { min(size.width,size.height) }
    let playerKeys:Bool
    var body:some View {
        if !player.playing.isEmpty || player.song != nil || player.dockLocal {
            let label = player.isPlaying ? tr("Пауза","Pause","Пауза"):tr("Відтворити","Play","Воспроизвести")
            if size.height > size.width {
                let keys = MediaKeyLayout(size:size,three:playerKeys)
                ZStack {
                    if playerKeys {
                        key(tr("Назад","Previous","Назад"),keys.keyWidth,player.previous).position(keys.previous)
                        key(tr("Далі","Next","Далее"),keys.keyWidth,player.next).position(keys.next)
                    }
                    key(label,keys.keyWidth,player.toggle).position(keys.play)
                }.frame(width:size.width,height:size.height)
            } else if playerKeys && size.width >= unit*2.9 {
                HStack(spacing:0) {
                    key(tr("Назад","Previous","Назад"),unit*0.56,player.previous)
                    key(label,unit*0.56,player.toggle)
                    key(tr("Далі","Next","Далее"),unit*0.56,player.next)
                }
                .frame(width:max(1,size.width-unit*1.07),height:unit,alignment:.bottomLeading)
            } else if !playerKeys {
                key(label,unit*0.74,player.toggle)
            }
        }
    }
    private func key(_ title:String,_ width:CGFloat,_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Color.clear.frame(width:width,height:unit*(size.height > size.width ? 0.51:playerKeys ? 0.54:1)).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}
