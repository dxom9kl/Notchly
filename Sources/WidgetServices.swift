import AppKit
import SwiftUI

@MainActor
final class WidgetServices {
    let day = WidgetDay()
    let clocks:ClockPulse
    let calendar:DockCalendar
    init(live:Bool = true) {
        calendar = DockCalendar(source:live ? AgendaStore():nil)
        people = DockPeople(live:live)
        clocks = ClockPulse(live:live)
        online = DockOnline(source:live ? .shared:nil)
        metrics = WidgetMetrics(live:live)
    }
    let people:DockPeople
    let audio = DockAudio()
    let shortcuts = DockShortcuts()
    let voice = VoiceNotes()
    let metrics:WidgetMetrics
    let online:DockOnline
    let ledger = AgentLedger()
    let terminal = DockTerminal()
    private var current = [DockEntry]()
    private var lastPace = 0.0
    private var detailed = false
    private var choices = [Bool]()
    private(set) var visible = Set<DockWidget>()

    func update(_ entries:[DockEntry],hub:Hub,expanded:Bool = false,switchesOpen:Bool = false) {
        let options = hub.dock.options
        let saver = hub.dock.batterySaver
        let pace = max(saver && !expanded ? 8:1,min(10,Double(options.preferences["metrics.pace"] ?? "") ?? 2))
        let sources = [hub.options.agents.codexActivity,hub.options.agents.claudeActivity]
        let settings = sources + [saver,switchesOpen]
        if current == entries,detailed == expanded,lastPace == pace, choices == settings { return }
        current = entries; lastPace = pace; detailed = expanded; choices = settings
        let set = Set(entries.compactMap(\.widget))
        visible = set
        clocks.use(set)
        var demand = set
        if expanded { demand.formUnion([.cpu,.rings,.network,.disk,.battery]) }
        hub.monitor.dockInterval = pace
        hub.monitor.inDock = !demand.isDisjoint(with:[.cpu,.rings,.memory])
        hub.agents.inDock = !set.isDisjoint(with:[.agents,.sessions,.limit,.limits,.usage])
        if set.contains(.usage) && sources.contains(true) { ledger.use(true,options:hub.options.agents) }
        else { ledger.use(false,options:hub.options.agents) }
        let volumes = Set(entries.filter { $0.widget == .disk }.map { $0.options["volume"] ?? "" })
        metrics.use(demand,pace:pace,volumes:volumes,all:expanded)
        // Quick controls have a static tile. Only the open card displays
        // microphone state. A dedicated mute tile remains live independently.
        audio.use(switchesOpen ? set.union([.switches]) : set.subtracting([.switches]),volume:hub.volume)
        online.savingEnergy = saver
        online.use(entries)
        people.use(entries)
        calendar.use(set)
    }
    func sync(_ hub:Hub, desktop:[DesktopPin] = []) {
        let options = hub.dock.options
        if terminal.view != nil,!desktop.contains(where:{ $0.entry.widget == .terminal }),
           (!options.enabled || !options.profiles.contains(where:{ $0.items.contains(where:{ $0.widget == .terminal }) })) {
            terminal.stop()
        }
        if !options.enabled && desktop.isEmpty { day.stop(); return }
        day.start(hub.dock)
        // A timer or note pinned only on the desktop still owns its diary.
        var profiles = options.profiles
        for pin in desktop {
            guard let i = profiles.firstIndex(where: { $0.id == pin.profile }),
                  !profiles[i].items.contains(where: { $0.id == pin.entry.id }) else { continue }
            profiles[i].items.append(pin.entry)
        }
        day.tidy(profiles)
        if terminal.running { terminal.apply(options.preferences) }
    }
    func dismiss() { voice.stop() }
    func shutdown(_ hub:Hub) {
        update([],hub:hub)
        day.stop(); voice.stop();terminal.stop();audio.mix.finish()
    }
}

extension DockWidget {
    @MainActor
    func popupSize(for hub: Hub) -> CGSize {
        if self == .terminal { return DockTerminal.size(hub.dock.options.preferences) }
        if [.track,.art,.player,.miniPlayer,.titleOnly].contains(self), let song = hub.player.song,
           hub.widgets.audio.sheets[song] != nil {
            switch hub.player.dockMusic.words {
            case .beside:return .init(width:590,height:230)
            case .alone:return .init(width:348,height:286)
            case .below:return .init(width:335,height:289)
            }
        }
        return popupSize
    }
    var popupSize: CGSize {
        switch self {
        case .time,.world,.dial,.dayTime,.dayRing,.bigTime,.seconds,.stacked,.watch,.flip:
            return .init(width:316,height:360)
        case .dayNumber,.dateLine,.yearDots,.monthDots,.calendar,.week,.nextEvent,.agenda,.twoEvents,.meeting:
            return .init(width:532,height:265)
        case .timer,.stopwatch: return .init(width:316,height:298)
        case .focus: return .init(width:312,height:328)
        case .waterTimer: return .init(width:332,height:423)
        case .water,.waterMini,.glass: return .init(width:317,height:322)
        case .mail: return .init(width:344,height:343)
        case .track,.art,.player,.miniPlayer,.titleOnly: return .init(width:320,height:220)
        case .muteMic: return .init(width:326,height:308)
        case .volume,.output: return .init(width:359,height:442)
        case .web: return .init(width:380,height:210)
        case .shortcut: return .init(width:380,height:252)
        case .switches: return .init(width:382,height:535)
        case .units: return .init(width:339,height:348)
        case .terminal: return .init(width:745,height:435)
        case .history,.capture: return .init(width:425,height:460)
        case .weather,.city,.forecast,.wind,.degrees,.hours,.days,.sun,.dateWeather:
            return .init(width:393,height:521)
        case .clipboard,.lastCopy: return .init(width:800,height:345)
        case .github: return .init(width:520,height:376)
        case .cpu,.memory,.disk,.network,.battery,.rings: return .init(width:387,height:467)
        case .agents,.sessions,.usage,.limits,.limit: return .init(width:392,height:463)
        default: return .init(width:390,height:390)
        }
    }
    var monitor: Bool { group == .system && self != .terminal }
}

/// The Dock already supplies the lens, blur and tint. Both bundled and local
/// widgets share it, with a small shadow on the marks for bright wallpapers.
struct DockWidgetFinish: ViewModifier {
    let theme: DockTheme
    let radius: CGFloat
    var sample = false
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:theme.pixel ? 3:radius,style:.continuous)
        let glass = theme.translucent && !solid
        content
            .foregroundStyle(theme.tileInk)
            .environment(\.colorScheme,theme.bright || theme.paper ? .light:.dark)
            .shadow(color:glass ? .black.opacity(0.52):.clear,radius:glass ? 1:0,y:0.6)
            .background {
                if theme.translucent {
                    if solid {
                        LinearGradient(colors:theme.colors,startPoint:.top,endPoint:.bottom)
                    } else if contrast == .increased {
                        Color.black.opacity(0.32)
                    }
                } else if sample && !theme.scenic {
                    LinearGradient(colors:theme.colors,startPoint:.top,endPoint:.bottom)
                } else if sample && theme == .railway {
                    Color(dock:0xffefd4)
                } else {
                    theme.tileColor
                }
            }
            .overlay {
                if theme.paper {
                    shape.strokeBorder(Color(dock:0x916e46).opacity(0.45),lineWidth:1)
                }
            }
            .clipShape(shape)
    }
}

struct DockWidgetTile:View {
    let hub:Hub
    let entry:DockEntry
    let widget:DockWidget
    let theme:DockTheme
    let size:CGSize
    let live:Bool
    var sample = false
    private var services: WidgetServices { hub.widgets }
    private var unit:CGFloat { min(size.width,size.height) }

    var body:some View {
        Group {
            switch widget {
            case .dial,.dayTime,.time,.world,.dayRing,.bigTime,.seconds,.stacked,.watch,.flip,.dayNumber,.dateLine,.monthDots,.yearDots,.calendar,.week:
                WidgetClockFace(entry:entry,widget:widget,theme:theme,size:size,sample:sample,pulse:services.clocks)
            case .focus,.timer,.stopwatch,.waterTimer:
                WidgetTimerFace(data:services.day,entry:entry,size:size,theme:theme)
            case .nextEvent,.agenda,.twoEvents,.meeting,.tasks:
                DockCalendarFace(data:services.calendar,entry:entry,size:size)
            case .note,.water,.glass,.waterMini:
                WidgetDailyFace(day:services.day,entry:entry,unit:unit,horizontal:size.width >= unit*1.77)
            case .mail,.contact,.favorites:
                DockPeopleFace(data:services.people,entry:entry,unit:unit)
            case .track,.art,.titleOnly,.player,.miniPlayer:
                WidgetMediaFace(player:hub.player,audio:services.audio,widget:widget,size:size)
            case .volume,.output,.muteMic:
                WidgetOutputFace(sound:hub.sound,audio:services.audio,widget:widget,unit:unit,width:size.width)
            case .weather,.city,.forecast,.wind,.degrees,.hours,.days,.sun,.dateWeather,.github:
                DockOnlineFace(data:services.online,entry:entry,size:size,widget:widget,theme:theme)
            case .cpu,.memory,.disk,.network,.battery,.rings:
                DockMetersFace(monitor:hub.monitor,metrics:services.metrics,powerSource:hub.power,widget:widget,size:size,volume:entry.options["volume"] ?? "")
            case .shortcut:
                let symbol = entry.options["symbol"].flatMap { WidgetShortcutPanel.symbols.contains($0) ? $0:nil } ?? widget.symbol
                Image(systemName:symbol).font(.system(size:unit*0.51,weight:.medium))
                    .frame(width:unit*0.9,height:unit*0.9)
                    .background(theme.translucent ? .clear:theme.accent.opacity(0.22),in:RoundedRectangle(cornerRadius:unit*0.23))
            case .shelf,.recent,.airdrop,.links,.capture,.history:
                DockFileFace(shelf:hub.shelf,day:services.day,shots:hub.shots,widget:widget,unit:unit)
            case .agents,.sessions,.limit,.limits,.usage:
                DockAgentFace(hub:hub,agents:hub.agents,ledger:services.ledger,entry:entry,size:size,live:live)
            case .snippets,.clipboard,.lastCopy:
                DockClipboardFace(board:hub.clipboard,day:services.day,widget:widget,unit:unit)
            case .voice,.switches,.picker,.emoji,.units,.web,.find,.terminal,.windows:
                Image(systemName:widget.symbol).font(.system(size:unit*0.46,weight:.medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(widget == .terminal && !theme.translucent ? Color.mint:theme.tileInk)
                    .frame(width:unit*0.87,height:unit*0.87)
                    .background {
                        if !theme.translucent {
                            let shape = RoundedRectangle(cornerRadius:theme.pixel ? 3:unit*0.22)
                            shape.fill(widget == .terminal ? Color(dock:0x141423):theme.tileInk.opacity(0.12))
                                .overlay(shape.strokeBorder(theme.tileInk.opacity(0.15)))
                        }
                    }
            }
        }.frame(width:size.width,height:size.height)
            .modifier(DockWidgetFinish(theme:theme,radius:unit*0.22,sample:sample))
            .accessibilityLabel(widget.label)
    }
}

struct DockWidgetPanel:View {
    let hub:Hub
    @ObservedObject var store: DockStore
    let entry: DockEntry
    let widget: DockWidget
    let profile: UUID
    let configure:()->Void
    let close:()->Void
    private var services:WidgetServices { hub.widgets }

    var body:some View {
        switch widget {
        case .dial,.dayTime,.time,.world,.dayRing,.bigTime,.seconds,.stacked,.watch,.flip,.timer,.stopwatch,
             .dayNumber,.dateLine,.yearDots,.monthDots,.calendar,.week,.nextEvent,.agenda,.twoEvents,.meeting,
             .track,.art,.player,.miniPlayer,.titleOnly:
            panel.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                .contextMenu {
                    Button(tr("Налаштувати","Configure","Настроить"),action:configure)
                    Button(tr("Закрити","Close","Закрыть"),action:close)
                }
        default:
            VStack(alignment:.leading,spacing:13) {
                DockPopoverTitle(title:entry.label,symbol:widget.symbol,configure:configure,close:close)
                panel.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }.foregroundStyle(.primary).padding(17)
        }
    }
    @ViewBuilder private var panel:some View {
        switch widget {
        case .dial,.dayTime,.time,.world,.dayRing,.bigTime,.seconds,.stacked,.watch,.flip,.timer,.stopwatch:
            WidgetChronology(data:services.day,store:store,profile:profile,entry:entry)
        case .dayNumber,.dateLine,.yearDots,.monthDots,.calendar,.week,.tasks,.nextEvent,.agenda,.twoEvents,.meeting:
            DockCalendarPanel(data:services.calendar,entry:entry) { id in
                store.edit(entry.id,profile:profile) { row in
                    row.options[widget == .tasks ? "list":"calendar"] = id.isEmpty ? nil:id
                }
            }
        case .water,.glass,.waterMini,.note: WidgetDailyPanel(day:services.day,entry:entry)
        case .focus,.waterTimer: WidgetTimerPanel(data:services.day,entry:entry)
        case .mail,.contact,.favorites: DockPeoplePanel(data:services.people,store:store,profile:profile,initial:entry)
        case .track,.art,.titleOnly,.player,.miniPlayer: DockMusicPanel(player:hub.player,audio:services.audio,close:close)
        case .output,.volume,.muteMic,.switches: DockSoundPanel(audio:services.audio,sound:hub.sound,store:store,commands:services.shortcuts,widget:widget)
        case .voice: VoiceNotesPanel(notes:services.voice,shelf:hub.shelf)
        case .history,.capture: WidgetCapturePanel(shots:hub.shots,store:store,history:widget == .history,close:close)
        case .picker: DockAction(title:tr("Вибрати колір","Pick a color"),symbol:"eyedropper") { close(); DockColorPicker.pick(hub.shots) }
        case .emoji: WidgetEmojiPanel(clipboard:hub.clipboard,close:close)
        case .web: WidgetWebSearch(store:store,close:close)
        case .units: WidgetUnitsPanel(clipboard:hub.clipboard)
        case .find,.recent: SearchFilesPanel(shelf:hub.shelf,recent:widget == .recent,close:close)
        case .windows: DockAction(title:tr("Вибрати вікно","Switch windows"),symbol:"macwindow.on.rectangle") { close(); store.toggleWindows() }
        case .weather,.city,.forecast,.wind,.degrees,.hours,.days,.sun,.dateWeather,.github:
            DockOnlinePanel(data:services.online,store:store,profile:profile,initial:entry)
        case .network,.disk,.cpu,.rings,.memory,.battery:
            DockMetersPanel(store:store,metrics:services.metrics,powerSource:hub.power,monitor:hub.monitor,entry:entry,profile:profile)
        case .terminal: DockTerminalPanel(terminal:services.terminal,store:store)
        case .airdrop,.shelf: WidgetShelfPanel(shelf:hub.shelf,airdrop:widget == .airdrop,close:close)
        case .links: WidgetLinksPanel(day:services.day,close:close)
        case .shortcut: WidgetShortcutPanel(store:store,commands:services.shortcuts,entry:entry,profile:profile)
        case .agents,.sessions,.limit,.limits,.usage: DockAgentPanel(hub:hub,agents:hub.agents,ledger:services.ledger,item:entry,close:close)
        case .clipboard,.lastCopy: DockClipboardPanel(board:hub.clipboard,close:close)
        case .snippets: DockSnippetsPanel(data:services.day,clipboard:hub.clipboard,close:close)
        }
    }
}
