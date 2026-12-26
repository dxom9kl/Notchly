import SwiftUI
import AppKit

struct DockChoice<Content:View>: View {
    let label:String
    let selected:Bool
    let hovered:Bool
    var subtitle:String?
    var height:CGFloat = 74
    var space:CGFloat = 7
    var inset:CGFloat = 8
    @ViewBuilder var content:()->Content
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:10,style:.continuous)
        VStack(spacing:space) {
            content().frame(maxWidth:.infinity).frame(height:height)
                .clipShape(RoundedRectangle(cornerRadius:7,style:.continuous))
            Text(label).font(.system(size:12.25,weight:.semibold))
                .foregroundStyle(.primary.opacity(0.90))
                .lineLimit(1).minimumScaleFactor(0.8).frame(height:16)
            if let subtitle {
                Text(subtitle).font(.system(size:11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.88).frame(maxWidth:.infinity).frame(height:30,alignment:.top).padding(.horizontal,4)
            }
        }
        .padding(inset)
        .background(hovered ? Color.primary.opacity(0.06):SettingsPaint.group,in:shape)
        .overlay(shape.strokeBorder(selected ? SettingsPaint.accent:SettingsPaint.line,lineWidth:selected ? 2:1))
        .overlay(alignment:.topTrailing) {
            if selected {
                Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white,SettingsPaint.accent).font(.system(size:16.5,weight:.semibold))
                    .background(SettingsPaint.group,in:Circle()).offset(x:4,y:-4)
            }
        }.contentShape(shape)
    }
}

struct DockMiniature:View {
    let theme:DockTheme
    let items:[DockSlot]
    let style:DockIcons
    let animated:Bool
    private var keys:Bool { theme == .stereo || theme == .railway }
    private var stripes:Bool { theme.optical || [.mist,.filament,.dew].contains(theme) }
    private static let fallback:[NSImage] = [
        DockStore.finderPath,"/System/Applications/Utilities/Terminal.app","/System/Applications/Music.app"
    ].map { NSWorkspace.shared.icon(forFile:$0) }
    var body:some View {
        ZStack {
            DockSampleBackground(stripes:stripes)
            DockSurface(theme:theme,animate:animated,backdrop:false,glass:.swatch,detached:34,ghoulRoom:25)
                .frame(width:theme == .stereo ? 110:97,height:theme == .stereo || theme == .ghoul ? 34:39)
                .offset(y:theme == .ghoul ? 14:9)
            HStack(spacing:0) {
                ForEach(0..<3,id:\.self) { i in
                    icon(i).frame(width:30,height:39)
                }
            }.offset(y:theme == .ghoul ? 14:9)
        }
    }
    private func icon(_ i:Int) -> some View {
        let item = items.indices.contains(i) ? items[i]:nil
        let selected = i == 1
        let image = item?.image ?? Self.fallback[i]
        let side:CGFloat = theme == .dew && selected ? 31:keys ? 16:24
        let y:CGFloat = keys ? -2.0:-3
        return ZStack {
            DockCellSurface(theme:theme,active:selected,hot:false,side:22,animated:animated)
                .frame(width:22,height:22).offset(y:theme == .stereo ? 0:y)
            DockAppArt(name:item?.name ?? ["Finder","Terminal","Music"][i],image:image,glyph:item?.glyph ?? "app",style:style,side:side,stamp:theme == .ghoul && style == .ghoul ? nil:item?.stamp,appPath:item?.appPath)
                .saturation(theme == .graphite && !selected ? 0.12:theme == .coffee ? 0.52:1)
                .offset(y:y-(theme == .dew && selected ? 3.5:0))
            DockRunningMark(marker:.theme,theme:theme,color:theme.accent,windows:1,selected:selected,vertical:false)
                .scaleEffect(0.64).offset(y:theme == .stereo ? 8:14)
        }
    }
}

struct DockPets: SettingsPart {
    @ObservedObject var store:DockStore
    @State private var hovering:DockPet?
    var body:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:164,maximum:220),spacing:12)],alignment:.leading,spacing:12) {
            ForEach(DockPet.allCases,id:\.self) { pet in
                Button {
                    store.options.pet = pet
                } label: {
                    DockChoice(label:pet.title,selected:store.options.pet == pet,hovered:hovering == pet,height:102) {
                        ZStack {
                            SettingsPaint.inset
                            if pet == .off {
                                Image(systemName:"nosign").foregroundStyle(.secondary).font(.system(size:30))
                            } else {
                                let type = pet.resolved(for:store.options.active.theme)
                                FriendSample(kind:type,side:51,move:hovering == pet && !store.batterySaver)
                            }
                        }
                    }
                }.buttonStyle(DockPressStyle()).onHover { over in hovering = over ? pet:nil }
            }
        }
        let pet = store.options.pet.resolved(for:store.options.active.theme)
        let follows = store.options.pet == .automatic
        let present = pet != .off && (!follows || [.coffee,.winter,.rain].contains(store.options.active.theme))
        if follows {
            Text(tr("У Lo-fi живе кіт, у Різдві — Санта, в Неоновому дощі — дрон. Для інших тем вибери улюбленця.",
                    "Lo-fi has a cat, Christmas has Santa and Neon Rain has a drone. Pick a pet for the other themes.",
                    "В Lo-fi живёт кот, в Рождестве — Санта, в «Неоновом дожде» — дрон. Для остальных тем выбери питомца."))
                .font(.callout).foregroundStyle(.secondary)
        }
        group {
            toggle(tr("Прогулянки","Walk along the Dock","Прогулки по Dock"),store.flagBinding("pet.motion",true),
                   tr("На нижній панелі. Натисни на улюбленця, щоб відкрити цю сторінку.",
                      "On the bottom Dock. Click the pet to come back here.",
                      "На нижней панели. Нажми на питомца, чтобы вернуться сюда."))
            if NSScreen.screens.count > 1 {
                divider
                row(tr("Дисплей","Display","Дисплей")) {
                    Picker("",selection:store.textBinding("pet.screen")) {
                        Text(tr("Авто","Auto","Авто")).tag("")
                        ForEach(NSScreen.screens,id:\.dockKey) { display in
                            Text(display.localizedName).tag(display.dockKey)
                        }
                    }.labelsHidden().fixedSize()
                }
            }
            divider
            toggle(tr("Взаємодія мишею","Pet responds to clicks","Реакция на курсор"),store.flagBinding("pet.click",true),
                   tr("Вимкни, щоб натискати крізь улюбленця.","Turn off to click through the pet.","Выключи, чтобы клики проходили сквозь питомца."))
            divider
            toggle(tr("Догляд","Pet care","Уход"),store.flagBinding("pet.care",true),
                   tr("Вимикай без втрати прогресу.","Taking a break keeps your progress.","Можно выключить, прогресс сохранится."))
            if pet.keepsJournal && store.options.flag("pet.care",true) {
                divider
                toggle(tr("Підказки при наведенні","Show needs on hover","Показывать просьбы при наведении"),store.flagBinding("pet.needs",true))
            }
            divider
            toggle(tr("Кнопка просторів","Workspace button","Кнопка разделов"),store.flagBinding("workspaceButton",true))
        }
        if present && pet.keepsJournal && store.options.flag("pet.care",true) {
            DockPlayroom(kind:pet,care:store.care,move:!store.batterySaver).id(pet)
        }
    }
}

struct DockMotionChoices: SettingsPart {
    @ObservedObject var store:DockStore
    @State private var hovering:DockPopupStyle?
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            heading(tr("Вікна віджетів","Widget popovers","Раскрытие виджетов"))
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:3),spacing:10) {
                ForEach(DockPopupStyle.allCases,id:\.self) { style in
                    Button { store.options.popover = style } label: {
                        DockChoice(label:style.title,selected:store.options.popover == style,hovered:hovering == style,height:114) {
                            DockRiseExample(style:style,hover:hovering == style,theme:store.options.active.theme)
                        }
                    }.buttonStyle(DockPressStyle()).onHover { over in hovering = over ? style:nil }
                }
            }
        }
    }
}

struct DockRiseExample: View {
    let style:DockPopupStyle
    let hover:Bool
    let theme:DockTheme
    @State private var active = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        let frame = CGRect(x:0,y:22,width:96,height:60)
        let source = CGRect(x:32,y:0,width:32,height:22)
        let rail = CGRect(x:-17.5,y:0,width:131,height:23)
        let opening = DockOpening(style:style,edge:.bottom,source:source,frame:frame,tray:rail)
        let corner:CGFloat = theme.pixel ? 7:12
        ZStack {
            if theme.translucent { DockSampleBackground(stripes:false) }
            else { SettingsPaint.inset }
            VStack(spacing:0) {
                Spacer(minLength:0)
                if style == .liquid {
                    lines.frame(width:96,height:60)
                        .modifier(DockExtrusion(opening:opening,theme:theme,reduced:reduce,closing:false,progress:active ? 1:0,previewTray:rail))
                } else {
                    lines.frame(width:96,height:60)
                        .background { DockCardFinish(theme:theme,corner:corner,source:opening.lensSource(previewTray:rail)) }
                        .modifier(DockFlyMotion(opening:opening,reduced:reduce,corner:corner,progress:active ? 1:0)).padding(.bottom,6)
                }
                HStack(spacing:5) {
                    ForEach(0..<7,id:\.self) { i in
                        RoundedRectangle(cornerRadius:theme.pixel ? 1:3)
                            .fill(i == 3 ? theme.accent:theme.plateInk.opacity(0.42))
                            .frame(width:13,height:13)
                    }
                }.padding(5).background {
                    if theme.translucent,let join = DockJoin(opening,DockRise(active ? 1:0,reduced:reduce)) {
                        DockJoinedGlass(join:join,theme:theme,card:false,preview:true)
                    } else {
                        DockSurface(theme:theme,backdrop:false,glass:.preview(rail,above:rail)).equatable().clipped()
                    }
                }
            }.padding(.bottom,2).scaleEffect(0.93)
                .environment(\.dockPopupTheme,theme)
        }
        .task(id:hover) {
            guard hover && !reduce else { active = true;return }
            active = false
            do { try await Task.sleep(for:.milliseconds(90)) } catch { return }
            withAnimation(style == .liquid ? .linear(duration:DockRise.duration):style == .floating ? .easeOut(duration:0.19):.spring(response:0.35,dampingFraction:0.76)) { active = true }
        }
    }
    private var lines:some View {
        VStack(spacing:4) {
            ForEach(0..<3,id:\.self) { i in
                HStack {
                    Circle().fill(theme.bright ? theme.foreground:theme.accent).frame(width:7,height:7)
                    Capsule().fill(CardInk().opacity(0.45)).frame(width:i == 1 ? 41:50,height:4)
                    Spacer()
                }
            }
        }.padding(.horizontal,14)
            .environment(\.colorScheme,theme.bright ? .light:.dark)
    }
}
