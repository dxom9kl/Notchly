import SwiftUI
import AppKit

struct WindowSettings: SettingsPart {
    @ObservedObject var store: DockStore
    var motionPage = false
    private var preferences: WindowPreferences { .init(store.options.preferences) }
    @State private var ax = AXIsProcessTrusted()
    @State private var access = CGPreflightScreenCaptureAccess()

    var body: some View {
        if motionPage {
            DockMotionChoices(store:store)
            previews
            transitions
        } else { switcher }
    }
    @ViewBuilder private var switcher:some View {
        group {
            row(tr("Перемикач вікон","Window switcher"),
                tr("Натисни коротко, щоб повернутись, або утримуй клавішу для вибору. Shift змінює напрямок.",
                   "Tap to go back. Hold the modifier to browse and release to switch. Shift reverses direction.")) {
                Button(tr("Спробувати","Try it"),action:store.toggleWindows)
                Toggle("",isOn:store.flagBinding("windows.switcher")).labelsHidden().controlSize(.small)
            }
            if preferences.enabled {
                divider
                row(tr("Сполучення клавіш","Shortcut")) {
                    Picker("",selection:store.flagBinding("windows.command")) {
                        Text("⌥ Tab").tag(false)
                        Text("⌘ Tab").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                divider
                toggle(tr("Вікна активної програми","Current app windows"),store.flagBinding("windows.same",true),
                       tr("⌥ та клавіша над Tab","Option and the key above Tab"))
            }
            divider
            toggle(tr("Змінювати простір Dock","Switch Dock workspaces"),store.flagBinding("windows.workspaces"),"⌃ ⌥ ←   ·   ⌃ ⌥ →")
            if !store.shortcutsFailed.isEmpty {
                let keys = store.shortcutsFailed.sorted().joined(separator:"   ")
                Text(tr("macOS не надала ці клавіші. Вибери інше сполучення або закрий інший перемикач.",
                        "macOS did not release these keys. Choose another shortcut or quit the other switcher.")+"  "+keys)
                    .foregroundStyle(.orange).font(.callout).padding(.vertical,10)
            }
        }
        heading(tr("Подання","Layout"))
        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:10) {
            ForEach(WindowPresentation.allCases,id:\.self) { mode in
                Button {
                    store.options.preferences["windows.style"] = mode.rawValue
                } label: { WindowModeSample(mode:mode,selected:mode == preferences.presentation) }
                .buttonStyle(DockPressStyle())
            }
        }
        Text(tr("Стрілки пересувають вибір, ↩ відкриває, Esc скасовує. W закриває вікно, M згортає, Q завершує програму. У списку додай Shift до команд. Вводь назву або вибери номер 1–9.",
                "Arrows select, Return opens, Esc cancels. W closes, M minimizes, Q quits. In List, hold Shift for commands. Type to filter or press 1–9 to open."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        filters
    }
    @ViewBuilder private var previews: some View {
        heading(tr("Попередній перегляд","Previews"))
        group {
            toggle(tr("Вікна при наведенні на програму","Show windows on hover"),store.flagBinding("windows.hover",true))
            if store.options.flag("windows.hover",true) {
                divider
                row(tr("Затримка","Delay")) {
                    Slider(value:$store.options.hoverDelay,in:0.05...2,step:0.05).frame(width:163)
                    Text(String(format:"%.2f s",store.options.hoverDelay)).monospacedDigit()
                }
            }
            divider
            toggle(tr("Мініатюри вікон","Window thumbnails"),store.flagBinding("windows.thumbnails"),
                   tr("За замовчуванням видно лише значки та назви. Знімки вікон залишаються в пам’яті до закриття.",
                      "Icons and titles are shown by default. Thumbnails stay in memory only until the panel closes."))
            if preferences.thumbnails && !access {
                divider
                row(tr("Запис екрана","Screen Recording"),tr("Потрібно для мініатюр.","Required for thumbnails.")) {
                    Button(tr("Дозволити…","Allow…")) {
                        if CGRequestScreenCaptureAccess() { access = true }
                        else if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            if !ax {
                divider
                row(tr("Універсальний доступ","Accessibility"),
                    tr("Без дозволу можна перейти до програми. Для окремих вікон та їх кнопок надай доступ.",
                       "Without access you can switch apps. Grant access to raise, close or minimize individual windows.")) {
                    Button(tr("Як надати доступ","Set up access")) { store.displaySettings(.menuBar) }
                }
            }
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            ax = AXIsProcessTrusted(); access = CGPreflightScreenCaptureAccess()
        }
    }
    @ViewBuilder private var filters: some View {
        heading(tr("Які вікна показувати","Which windows to include"))
        group {
            toggle(tr("Лише поточний робочий стіл","Current Space only"),store.flagBinding("windows.space"))
            divider; toggle(tr("Лише поточний дисплей","Current display only"),store.flagBinding("windows.display"))
            divider; toggle(tr("Згорнуті вікна","Minimized windows"),store.flagBinding("windows.minimized",true))
            divider; toggle(tr("Приховані програми","Hidden apps"),store.flagBinding("windows.hidden",true))
            divider; toggle(tr("Програми без вікон","Apps without windows"),store.flagBinding("windows.apps",true))
            divider; toggle(tr("За назвою програми","Sort by app name"),store.flagBinding("windows.alpha"),
                            tr("Інакше за останнім використанням.","Otherwise sorted by recent use."))
        }
    }
    @ViewBuilder private var transitions: some View {
        heading(tr("Рух і виділення","Motion and focus"))
        group {
            row(tr("Поява","Entrance")) {
                Picker("",selection:store.textBinding("windows.motion","rise")) {
                    Text(tr("Проявлення","Fade")).tag("fade")
                    Text(tr("Підйом","Rise")).tag("rise")
                    Text(tr("Фокус","Focus")).tag("focus")
                    Text(tr("Одразу","Instant")).tag("instant")
                }.labelsHidden().fixedSize()
            }
            divider
            row(tr("Вибір","Selection")) {
                Picker("",selection:store.textBinding("windows.emphasis","border")) {
                    Text(tr("Рамка","Border")).tag("border")
                    Text(tr("Масштаб","Scale")).tag("scale")
                    Text(tr("Сяйво","Glow")).tag("glow")
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            divider; toggle(tr("Виліт до панелі","Fly to Dock on selection"),store.flagBinding("windows.fly",true))
            divider
            row(tr("Згортання","Minimize"),
                tr("Застосовується до мініатюр у Notchly. Якщо мініатюра недоступна, діє системний ефект.",
                   "For windows minimized from a Notchly preview. macOS handles the transition when no preview is available.")) {
                Picker("",selection:store.textBinding("windows.minimize","system")) {
                    Text("macOS").tag("system")
                    Text(tr("Джин","Genie")).tag("genie")
                    Text(tr("М’який джин","Soft genie")).tag("softGenie")
                    Text(tr("Лійка","Funnel")).tag("funnel")
                    Text(tr("Масштаб","Scale")).tag("scale")
                }.labelsHidden().fixedSize()
            }
        }
    }
}

private struct WindowModeSample: View {
    let mode: WindowPresentation
    let selected: Bool
    var body: some View {
        VStack(spacing:7) {
            ZStack {
                switch mode {
                case .grid:
                    VStack(spacing:3) {
                        ForEach(0..<2,id:\.self) { y in HStack(spacing:3) { ForEach(0..<3,id:\.self) { x in block(x == 1 && y == 0,21,15) } } }
                    }
                case .ribbon: HStack(spacing:4) { block(false,21,21); block(true,37,32); block(false,21,21) }
                case .stage: VStack(spacing:3) { block(true,57,28); block(false,41,5) }
                case .dock:
                    HStack(alignment:.bottom,spacing:4) { block(false,15,15); block(true,24,24); block(false,15,15) }
                        .padding(5).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                case .fan:
                    block(false,36,28).rotationEffect(.degrees(-17)).offset(x:-19,y:4)
                    block(false,36,28).rotationEffect(.degrees(17)).offset(x:19,y:4)
                    block(true,39,31)
                case .list:
                    VStack(spacing:4) { block(false,68,8);block(true,68,8);block(false,68,8) }
                }
            }.frame(maxWidth:.infinity).frame(height:58)
                .background(LinearGradient(colors:[Color(dock:0x2b334a),Color(dock:0x161523)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:11))
            HStack { Text(mode.label); if selected { Image(systemName:"checkmark.circle.fill").foregroundStyle(.tint) } }
                .font(.system(size:12,weight:.medium))
        }.padding(6).background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.tint.opacity(selected ? 0.84:0),lineWidth:1.4))
    }
    private func block(_ selected:Bool,_ w:CGFloat,_ h:CGFloat) -> some View {
        RoundedRectangle(cornerRadius:4).fill(selected ? Color(dock:0x9addff):Color(dock:0x565d70)).frame(width:w,height:h)
    }
}
