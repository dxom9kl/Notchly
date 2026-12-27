import SwiftUI

enum AwakeLook: String, CaseIterable {
    case glass, dark, light
    var title: String {
        switch self {
        case .glass: "Liquid Glass"
        case .light: tr("Світла","Light","Светлая")
        case .dark: tr("Темна","Dark","Тёмная")
        }
    }
    var symbol: String {
        switch self {
        case .glass: "drop.fill"
        case .dark: "moon.fill"
        case .light: "sun.max.fill"
        }
    }
}

extension Color {
    static func awakeLilac(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? obLilac : Color(dock: 0x6241b4)
    }

    static func awakeBlue(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? obBlue : Color(dock: 0x135f9d)
    }
}

// One layer of Liquid Glass behind the entire page, just like IslandRoot.
private struct AwakeTile<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if scheme == .light {
            content.background(.black.opacity(0.055), in: shape)
        } else {
            content.tile(in: shape)
        }
    }
}

extension View {
    func awakeTile(in shape: some Shape) -> some View { modifier(AwakeTile(shape: shape)) }

    #if NOTCHLY_TEST_FIXTURES
    @MainActor func awakeSurface(_ look: AwakeLook, hub: Hub) -> some View {
        background(look == .light ? Color.white : Color.black)
            .environment(\.tileLook, look == .glass ? .shaded : .black)
            .environment(\.colorScheme, look == .light ? .light : .dark)
    }
    #endif
}

/// The system switch goes grey in a non-key menu panel, even when on.
private struct AwakeSwitch: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var size
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    let animated: Bool

    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small
        return Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Color.awakeLilac(scheme) : Color.primary.opacity(0.16))
                .frame(width:small ? 32:40,height:small ? 18:23)
                .overlay(alignment:configuration.isOn ? .trailing:.leading) {
                    Circle().fill(.white).frame(width:small ? 13:18,height:small ? 13:18)
                        .padding(2.5).shadow(color:.black.opacity(0.18),radius:1,y:1)
                }
                .animation(reduced || !animated ? nil:.easeOut(duration:0.17),value:configuration.isOn)
                .opacity(enabled ? 1:0.5)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn:configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

struct AwakePanel: View {
    static let size = CGSize(width: 602, height: 222 + NavPill.gap + NavPill.height)
    @ObservedObject var hub: Hub
    @ObservedObject var quick: QuickControls
    @ObservedObject private var awake = AwakeController.shared
    var more: (() -> Void)?
    var close: () -> Void
    var overWindow = false
    #if NOTCHLY_TEST_FIXTURES
    var initialTab = 0
    #endif
    @State private var tab = 0
    @State private var deadline = Date().addingTimeInterval(3600)
    @State private var inspection = UUID()
    @State private var opened = false
    @AppStorage("notchly.awake.look") private var customLook: AwakeLook?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Namespace private var selection
    @Namespace private var material
    private var look: AwakeLook { customLook ?? (hub.options.appearance.glass ? .glass : .dark) }
    private var scheme: ColorScheme { look == .light ? .light : .dark }
    private var ink: Color { Color.awakeBlue(scheme) }
    private var accent: Color { Color.awakeLilac(scheme) }
    private var still: Bool { reduced || !hub.options.behavior.animations }
    private var glass: Bool { look == .glass && LiquidGlass.available && !solid }
    private var appearance: PanelOptions.Appearance {
        var result = hub.options.appearance
        // The window scales the whole accessory, including the corner radius.
        result.percent = 100
        result.glass = look == .glass
        return result
    }
    private var title: String { tr("Не присипляти Mac","Keep Mac awake","Не усыплять Mac") }
    private var iconBinding: Binding<String?> {
        Binding(get:{ hub.options.menuBar.symbol },set:{ symbol in
            var options = hub.options.menuBar
            options.symbol = symbol
            options.icon = true
            hub.options.menuBar = options
        })
    }

    var body: some View {
        VStack(spacing: NavPill.gap) {
            ZStack {
                if look == .light {
                    Color(white: 0.985)
                } else {
                    PanelFill(appearance: appearance, overWindow: overWindow, still: still)
                }
                Group {
                    if tab == 0 { timerPage }
                    else { reasonsPage }
                }
                .frame(width: 536, height: 190)
                .legible(on: glass)
                .transition(.opacity)
            }
            .frame(width: Self.size.width, height: 222)
            .clipShape(Island(radius: appearance.corner))
            .scaleEffect(opened ? 1 : 0.93, anchor: .top)
            .opacity(opened ? 1 : 0)
            navigation
                .offset(y: opened ? 0 : -12)
                .opacity(opened ? 1 : 0)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(scheme == .light ? Color.black : .white)
        .tint(accent)
        .buttonStyle(SoftAction())
        .toggleStyle(AwakeSwitch(animated: !still)).controlSize(.small)
        .environment(\.tileLook, !glass ? .black : overWindow ? .shaded : .clear)
        .environment(\.colorScheme, scheme)
        .environment(\.locale, hub.language.locale)
        .onAppear {
            #if NOTCHLY_TEST_FIXTURES
            tab = initialTab
            opened = true
            #else
            withAnimation(still ? nil : Motion.opening) { opened = true }
            #endif
        }
        .onChange(of: tab, initial: true) { _, new in quick.inspect(inspection, new == 1) }
        .onDisappear { quick.inspect(inspection, false) }
        .transaction { if still { $0.disablesAnimations = true } }
    }

    private var timerPage: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                header
                Spacer(minLength: 5)
                timerContent
                Spacer(minLength: 5)
                screen
            }.frame(width: 265)
            Rectangle().fill(.primary.opacity(0.14)).frame(width: 1).padding(.vertical, 2)
            VStack(spacing: 8) {
                QuickControlsBar(hub: hub, quick: quick, desktop: DesktopWidgets.shared, sound: hub.sound, close: close)
                    .frame(height: 126, alignment: .top)
                markChooser
            }.frame(width: 242)
        }
    }

    private var header: some View {
        HStack(spacing:11) {
            AwakeEmblem(active:awake.active,fraction:awake.remainingFraction)
                .frame(width:52,height:52).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text("Awake").font(.system(size:18,weight:.semibold))
                if let until = awake.manualEnd,awake.active {
                    HStack(spacing:5) {
                        Image(systemName:"timer")
                        Text(until,style:.timer).monospacedDigit().fixedSize()
                        if !awake.activeReasons.isEmpty { Text("· +\(awake.activeReasons.count)") }
                    }.foregroundStyle(ink).help(awake.summary)
                } else {
                    Text(awake.active || awake.lowBattery || awake.failed ? awake.summary : title)
                        .lineLimit(2).foregroundStyle(awake.active || awake.failed || awake.lowBattery ? ink:Color.secondary)
                        .help(awake.summary)
                }
            }.font(.system(size:12,weight:.medium))
            Spacer(minLength:3)
            Toggle(title,isOn:Binding(get:{ awake.active },set:{ on in
                if on { awake.repeatLast() } else { awake.stopAll() }
            })).labelsHidden().controlSize(.regular).tint(accent).disabled(awake.lowBattery)
                .help(awake.active ? tr("Зупинити все","Stop all","Остановить всё"):title)
        }
    }

    private var markChooser: some View {
        VStack(spacing:5) {
            HStack {
                Text(tr("Значок у меню","Menu bar icon","Значок в строке меню"))
                    .font(.system(size:12,weight:.semibold))
                Spacer()
                if let name = hub.options.menuBar.symbol, let selected = AwakeMark(rawValue:name) {
                    Text(selected.title).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                }
            }
            AwakeMarkPicker(symbol:iconBinding,active:awake.active,remainingFraction:awake.remainingFraction)
        }
    }

    private var navigation: some View {
        let style = hub.options.tabs.style
        return HStack(spacing: 2) {
            page(0, "timer", tr("Таймер","Timer","Таймер"))
            page(1, "checklist", tr("Завдання","Tasks","Задачи"))
            page(2, "slider.horizontal.3", tr("Правила","Rules","Правила"))
            separator
            tool("link", tr("Як у вирізу","Match the notch","Как у чёлки"), selected: customLook == nil) { customLook = nil }
            ForEach(AwakeLook.allCases, id: \.self) { item in
                tool(item.symbol, item.title, selected: customLook == item) { customLook = item }
            }
            separator
            tool("gearshape.fill", tr("Налаштування","Settings","Настройки")) {
                close()
                hub.settingsPage = .menuBar
                hub.openSettings()
            }
            if let more {
                tool("ellipsis.circle", tr("Усе меню","Full menu","Всё меню")) { close(); more() }
            } else {
                tool("xmark", tr("Готово","Done","Готово"), action: close)
            }
        }
        .modifier(NotchPill(style: style, glass: style == .glass && glass, overWindow: overWindow, light: look == .light))
        .animation(still ? nil : Motion.page, value: tab)
    }

    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.2)).frame(width: 1, height: 16).padding(.horizontal, 4)
    }

    private func page(_ index: Int, _ symbol: String, _ label: String) -> some View {
        NotchTab(symbol: symbol, title: label, on: tab == index, named: hub.options.tabs.labels && tab == index,
                 style: hub.options.tabs.style, space: selection, light: look == .light) {
            withAnimation(still ? nil : Motion.page) { tab = index }
        }
    }

    private func tool(_ symbol: String, _ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        NotchTab(symbol: symbol, title: label, on: selected, named: false, style: hub.options.tabs.style,
                 space: material, light: look == .light, action: action)
    }

    private var screen: some View {
        VStack(alignment: .leading, spacing: 2) {
            switchRow(tr("Залишати екран увімкненим","Keep the screen on","Оставить экран включённым"),
                      icon: "sun.max.fill", isOn: $awake.keepDisplayOn)
            if awake.displayActive && !awake.keepDisplayOn {
                hint(tr("Показ залишає екран увімкненим.","Presentation keeps the display on.","Во время показа экран остаётся включённым."))
            }
        }
    }

    private func hint(_ label: String) -> some View {
        Text(label).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
    }

    private func switchRow(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).renderingMode(.template).symbolRenderingMode(.monochrome)
                .foregroundStyle(accent.gradient).frame(width: 18).accessibilityHidden(true)
            Text(title).lineLimit(1).minimumScaleFactor(0.9)
            Spacer(minLength: 2)
            Toggle(title, isOn: isOn).labelsHidden()
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private var timerContent: some View {
        HStack(spacing:6) {
            ForEach([15,30,60,0],id:\.self) { minutes in
                let label = minutes == 0 ? "∞" : minutes == 60 ? tr("1 год","1 hr","1 ч") :
                    tr("\(minutes) хв","\(minutes) min","\(minutes) мин")
                let selected = awake.activePreset == minutes
                Button { awake.start(minutes:minutes) } label: {
                    HStack(spacing:5) {
                        if minutes != 0 {
                            ZStack {
                                Circle().stroke(.secondary.opacity(0.28),lineWidth:2.5)
                                Circle().trim(from:0,to:Double(minutes)/60)
                                    .stroke(ink,style:StrokeStyle(lineWidth:2.5,lineCap:.round)).rotationEffect(.degrees(-90))
                            }.frame(width:12,height:12)
                            Text(label).lineLimit(1).minimumScaleFactor(0.87)
                        } else { Image(systemName:"infinity").font(.system(size:17,weight:.semibold)) }
                    }.font(.system(size:11,weight:.semibold))
                        .frame(maxWidth:.infinity,minHeight:34)
                        .foregroundStyle(selected ? ink:Color.primary)
                        .background(ink.opacity(selected ? 0.2 : 0), in: Capsule())
                        .awakeTile(in: Capsule())
                }
                    .accessibilityLabel(minutes == 0 ? tr("Без обмеження","Indefinitely","Бессрочно") : label)
                    .accessibilityAddTraits(selected ? .isSelected:[])
            }
        }.disabled(awake.lowBattery)
        Spacer(minLength: 6)

        HStack(spacing:8) {
            if awake.manualActive {
                if let end = awake.manualEnd {
                    Image(systemName:"clock").foregroundStyle(.secondary)
                    Text(end,style:.time).font(.callout.monospacedDigit())
                    Button { awake.extend() } label: {
                        Text(tr("+15 хв","+15 min","+15 мин")).frame(height:27).padding(.horizontal,9)
                            .awakeTile(in: Capsule())
                    }
                }
                Spacer()
                Button { awake.stopManual() } label: {
                    Label(tr("Зупинити","Stop","Остановить"),systemImage:"stop.fill")
                        .frame(height:27).padding(.horizontal,9)
                        .foregroundStyle(scheme == .light ? Color.red : obCoral)
                        .background(Color.red.opacity(0.11), in: Capsule()).awakeTile(in: Capsule())
                }
            } else {
                Image(systemName:"clock").foregroundStyle(.secondary)
                DatePicker(tr("До","Until","До"),selection:$deadline,displayedComponents:.hourAndMinute)
                    .datePickerStyle(.stepperField)
                if !Calendar.current.isDateInToday(nextDeadline()) { hint(tr("Завтра","Tomorrow","Завтра")) }
                Spacer()
                Button { awake.start(until:nextDeadline()) } label: {
                    Label(tr("Почати","Start","Начать"),systemImage:"play.fill")
                        .frame(height:28).padding(.horizontal,12).foregroundStyle(ink)
                        .background(ink.opacity(0.15), in: Capsule()).awakeTile(in: Capsule())
                }.disabled(awake.lowBattery)
            }
        }.font(.system(size:11,weight:.semibold)).frame(minHeight:30)
    }
    private func nextDeadline() -> Date {
        let calendar = Calendar.current
        return calendar.nextDate(after:Date(),matching:calendar.dateComponents([.hour,.minute],from:deadline),
                                 matchingPolicy:.nextTime) ?? deadline
    }

    private var reasonsPage: some View {
        let rules = tab == 2
        let choices = AwakeReason.allCases.filter { rules || awake.availableReasons.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                NotchlyMark(side: 30)
                if rules {
                    hint(tr("Правила діють, поки триває хоча б одна вибрана подія. Кришку залиш відкритою.",
                            "Rules apply while any selected activity lasts. Leave the lid open.",
                            "Правила действуют, пока активно хотя бы одно условие. Оставь крышку открытой."))
                } else {
                    hint(tr("До завершення останньої задачі кожного вибраного типу.",
                            "Until the last task of each selected type finishes.",
                            "До завершения последней задачи каждого выбранного типа."))
                }
            }
            if choices.isEmpty {
                Label(tr("Немає активних завдань","No active tasks","Активных задач нет"), systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 30), GridItem(.flexible())], spacing: 10) {
                    ForEach(choices, id: \.self) { reason in
                        switchRow(reason.label, icon: awake.activeReasons.contains(reason) ? "checkmark.circle.fill" : reason.glyph,
                                  isOn: binding(for: reason, rules: rules))
                            .disabled(!rules && awake.lowBattery)
                    }
                }
                Spacer(minLength: 0)
            }
            Rectangle().fill(.primary.opacity(0.14)).frame(height: 1)
            if rules { powerOptions }
            else { screen.frame(width: 253) }
        }
    }

    private func binding(for reason: AwakeReason, rules: Bool) -> Binding<Bool> {
        Binding(get: { (rules ? awake.enabledRules : awake.activeReasons).contains(reason) }, set: { enabled in
            if !rules { awake.select(reason, enabled: enabled) }
            else if enabled { awake.enabledRules.insert(reason) }
            else { awake.enabledRules.remove(reason) }
        })
    }

    private var powerOptions: some View {
        HStack(spacing: 30) {
            switchRow(tr("Автоматично лише від мережі","Automatic rules only on AC","Автоправила только от сети"),
                      icon: "powerplug.fill", isOn: $awake.requireAC).frame(width: 253)
            let stop = tr("Зупиняти при заряді","Stop at battery level","Остановить при заряде")
            HStack(spacing: 6) {
                Image(systemName: "battery.25percent").renderingMode(.template)
                    .foregroundStyle(accent.gradient).frame(width: 18)
                Text(stop).lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                Picker(stop, selection: $awake.batteryThreshold) {
                    Text(tr("Ніколи","Never","Никогда")).tag(0)
                    ForEach([5,10,15,20,25,30,40,50], id: \.self) { Text("\($0)%").tag($0) }
                }.labelsHidden().fixedSize()
            }
        }
    }
}
