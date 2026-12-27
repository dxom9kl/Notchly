import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

var advancedTitle: String { tr("Додаткові налаштування", "Advanced Settings") }

@MainActor
final class SettingsController: NSWindowController {
    private var observations = Set<AnyCancellable>()
    private let hub: Hub
    private var host: NSHostingView<AnyView>?

    init(hub: Hub) {
        self.hub = hub
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width:1180,height:800)
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:min(available.width,1180),height:min(available.height,800)),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        // Only the title bar should move the window. The rest belongs to its controls.
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.minSize = NSSize(width: 760, height: 548)
        fill()
        window.center()
        window.setFrameAutosaveName("NotchlySettings")
        // A window saved by an older version can be too low for all pages in the sidebar.
        if window.frame.height < window.minSize.height {
            var frame = window.frame
            frame.origin.y -= window.minSize.height - frame.height
            frame.size.height = window.minSize.height
            window.setFrame(frame, display: false)
        }
        hub.$language.receive(on: DispatchQueue.main).sink { [weak window] _ in
            window?.title = "Notchly — " + advancedTitle
        }.store(in: &observations)
        // Agents are asked only while their page is in front of the user.
        hub.$settingsPage.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.follow(closing: false) }.store(in: &observations)
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.willCloseNotification, object: window)
            .merge(with: center.publisher(for: NSWindow.didMiniaturizeNotification, object: window))
            .sink { [weak self] _ in self?.follow(closing: true) }.store(in: &observations)
        center.publisher(for: NSWindow.didDeminiaturizeNotification, object: window)
            .sink { [weak self] _ in self?.follow(closing: false) }.store(in: &observations)
        center.publisher(for: NSWindow.willCloseNotification, object: window).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.empty() }.store(in: &observations)
    }

    /// All pages with their pictures take 40 MB. A closed window needs none of them.
    private func fill() {
        guard let window, host == nil else { return }
        let view = NSHostingView(rootView: AnyView(SettingsView(hub: hub, tray: hub.tray)))
        view.sizingOptions = []
        window.contentView = view
        host = view
    }
    private func empty() {
        guard let window, let host, !window.isVisible, !window.isMiniaturized else { return }
        // SwiftUI changes nothing in a hidden window by itself, and macOS holds on to this view.
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        window.contentView = NSView()
        self.host = nil
    }

    required init?(coder: NSCoder) { fatalError("Notchly uses programmatic windows") }

    private func follow(closing: Bool) {
        hub.agents.inSettings = !closing && window?.isVisible == true && window?.isMiniaturized == false && hub.settingsPage == .agents
    }

    func show() {
        defer { follow(closing: false) }
        guard let window else { return }
        fill()
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

enum SettingsPage: CaseIterable {
    case behavior, access, dockThemes, dock, dockDisplays, dockMotion, windows, dockWorkshop, dockPets, dockSpaces, dockWidgets, popups, media, dockCalendar, dockClock, dockWeather, dockDeveloper, dockTerminal, dockMetrics, dockPaste, agents, shots, appearance, compact, tabs, home, menuBar, bubble, about

    var title: String {
        switch self {
        case .behavior: tr("Основні","General")
        case .access: tr("Дозволи","Permissions")
        case .dockThemes: tr("Теми","Themes")
        case .dock: "Dock"
        case .dockDisplays: tr("Дисплеї","Displays")
        case .dockMotion: tr("Анімації","Animations")
        case .windows: tr("Перемикач вікон","Window switcher")
        case .dockWorkshop: tr("Майстерня","Workshop")
        case .dockPets: tr("Улюбленці","Pets")
        case .dockSpaces: tr("Простори","Workspaces")
        case .dockWidgets: tr("Віджети","Widgets")
        case .popups: tr("Індикатори","Live Activities")
        case .media: tr("Музика","Music")
        case .dockCalendar: tr("Календар","Calendar")
        case .dockClock: tr("Годинники","Clock")
        case .dockWeather: tr("Погода","Weather")
        case .dockDeveloper: "GitHub"
        case .dockTerminal: tr("Термінал","Terminal")
        case .dockMetrics: tr("Система","System monitor")
        case .dockPaste: tr("Буфер обміну","Clipboard")
        case .agents: tr("Агенти","Agents")
        case .shots: tr("Знімки екрана","Screenshots")
        case .appearance: tr("Вигляд","Appearance")
        case .compact: tr("Згорнута чолка","Compact notch")
        case .tabs: tr("Вкладки","Tabs")
        case .home: tr("Огляд","Home")
        case .menuBar: tr("Рядок меню","Menu bar")
        case .bubble: tr("Бульбашка","Bubble")
        case .about: tr("Про Notchly","About Notchly")
        }
    }
    var icon: String {
        switch self {
        case .behavior: "gear-six"
        case .access: "shield-check"
        case .dockThemes: "palette"
        case .dock: "square-half-bottom"
        case .dockDisplays: "monitor"
        case .dockMotion: "arrows-in-simple"
        case .windows: "cards-three"
        case .dockWorkshop: "paint-brush"
        case .dockPets: "paw-print"
        case .dockSpaces: "stack"
        case .dockWidgets: "squares-four"
        case .popups: "pulse"
        case .media: "music-notes"
        case .dockCalendar: "calendar-blank"
        case .dockClock: "clock"
        case .dockWeather: "cloud-sun"
        case .dockDeveloper: "github-logo"
        case .dockTerminal: "terminal-window"
        case .dockMetrics: "cpu"
        case .dockPaste: "clipboard-text"
        case .agents: "sparkle"
        case .shots: "camera"
        case .appearance: "app-window"
        case .compact: "selection"
        case .tabs: "layout"
        case .home: "house"
        case .menuBar: "sliders-horizontal"
        case .bubble: "chat-circle-dots"
        case .about: "info"
        }
    }
    var symbol: String {
        switch self {
        case .behavior: "gearshape"
        case .access: "shield.lefthalf.filled"
        case .dockThemes: "paintpalette"
        case .dock: "dock.rectangle"
        case .dockDisplays: "display"
        case .dockMotion: "arrow.down.right.and.arrow.up.left"
        case .windows: "macwindow.on.rectangle"
        case .dockWorkshop: "paintbrush"
        case .dockPets: "pawprint"
        case .dockSpaces: "square.stack.3d.up"
        case .dockWidgets: "square.grid.2x2"
        case .popups: "waveform.path.ecg"
        case .media: "music.note"
        case .dockCalendar: "calendar"
        case .dockClock: "clock"
        case .dockWeather: "cloud.sun"
        case .dockDeveloper: "chevron.left.forwardslash.chevron.right"
        case .dockTerminal: "terminal"
        case .dockMetrics: "cpu"
        case .dockPaste: "list.clipboard"
        case .agents: "sparkles"
        case .shots: "camera.viewfinder"
        case .appearance: "paintpalette.fill"
        case .compact: "rectangle.compress.vertical"
        case .tabs: "rectangle.3.group.fill"
        case .home: "house.fill"
        case .menuBar: "menubar.rectangle"
        case .bubble: "bubbles.and.sparkles.fill"
        case .about: "info.circle"
        }
    }
    var color: Color {
        switch self {
        case .behavior: Color(dock:0x8d8c91)
        case .access: Color(dock:0x32cb5c)
        case .dockThemes: Color(dock:0x6771ee)
        case .dock: Color(dock:0x3bc5e6)
        case .dockDisplays: Color(dock:0x7465f6)
        case .dockMotion: Color(dock:0xfa4266)
        case .windows: Color(dock:0xdd46ee)
        case .dockWorkshop: Color(dock:0xff982e)
        case .dockPets: Color(dock:0xbb8c66)
        case .dockSpaces: Color(dock:0x248de9)
        case .dockWidgets: Color(dock:0x178cea)
        case .popups: Color(dock:0x7367ff)
        case .media: Color(dock:0xfa3d5f)
        case .dockCalendar: Color(dock:0xf14d45)
        case .dockClock: Color(dock:0xf7a22c)
        case .dockWeather: Color(dock:0x27bfca)
        case .dockDeveloper: Color(dock:0x46c968)
        case .dockTerminal: Color(dock:0x77757e)
        case .dockMetrics: Color(dock:0x9980e3)
        case .dockPaste: Color(dock:0x3194e8)
        case .agents: Color(dock:0x7362e8)
        case .shots: Color(dock:0x2388ee)
        case .appearance: Color(dock:0x9355ee)
        case .compact: Color(dock:0x4986eb)
        case .tabs: Color(dock:0x6972ec)
        case .home: Color(dock:0x12b8b4)
        case .menuBar: Color(dock:0xed5275)
        case .bubble: Color(dock:0x5cc6ec)
        case .about: Color(dock:0x717279)
        }
    }
    var caption: String {
        switch self {
        case .behavior: tr("Запуск Notchly та реакція на вказівник.","How Notchly opens, responds to the pointer and starts up.","Запуск Notchly и поведение при наведении.")
        case .access: tr("Дозволи для окремих можливостей.","Choose which features can use the system.","Доступ к функциям macOS для отдельных возможностей.")
        case .dockThemes: tr("Наведи вказівник на тему, щоб побачити її на Dock.","Choose a finish. See it on your Dock as you browse.","Как выглядит Dock. Наведи на тему, чтобы примерить её на панели.")
        case .dock: tr("Положення, розмір і поведінка Dock.","Size, position and behavior of your Dock.","Положение, размер и поведение Dock.")
        case .dockDisplays: tr("Вибери простір та край для кожного дисплея.","Choose a workspace and an edge for each display.","Выбери раздел и сторону на каждом дисплее.")
        case .dockMotion: tr("Попередній перегляд вікон, згортання та відкриття віджетів.","Preview windows, minimize effects and the way widgets open.","Просмотр окон, сворачивание и раскрытие виджетов.")
        case .windows: tr("Вибери спосіб перемикання між вікнами з клавіатури.","Choose how to switch between windows with the keyboard.","Выбери, как переключаться между окнами с клавиатуры.")
        case .dockWorkshop: tr("Стиль значків цього простору та власні зображення.","Style the icons of this workspace or choose your own artwork.","Стиль значков в этом разделе и свои изображения.")
        case .dockPets: tr("Вибери друга для свого Dock.","Pick a companion for your Dock.","Выбери, кто будет жить в Dock.")
        case .dockSpaces: tr("Програми, файли, віджети й тема кожного простору.","Give each workspace its own apps, files, widgets and theme.","У каждого раздела свои приложения, файлы, виджеты и тема.")
        case .dockWidgets: tr("Натисни віджет, щоб додати його до Dock чи прибрати. Перетягни його вздовж Dock, щоб перемістити.","Click a widget to add it to the Dock or remove it. Drag it along the Dock to move it.","Нажми на виджет, чтобы добавить его в Dock или убрать. Перетащи вдоль Dock, чтобы переместить.")
        case .popups: tr("Вибери місце для кожного індикатора. Унизу картки мають тему Dock.","Choose a position for each indicator. Cards at the bottom use the Dock theme.","Выбери место для каждого индикатора. Снизу карточки используют тему Dock.")
        case .media: ""
        case .dockCalendar: ""
        case .dockClock: ""
        case .dockWeather: ""
        case .dockDeveloper: ""
        case .dockTerminal: ""
        case .dockMetrics: ""
        case .dockPaste: ""
        case .agents: ""
        case .shots: ""
        case .appearance: ""
        case .compact: ""
        case .tabs: ""
        case .home: ""
        case .menuBar: ""
        case .bubble: ""
        case .about: ""
        }
    }
    var canReset:Bool {
        switch self {
        case .about,.access,.dockSpaces,.dockWidgets,.dockCalendar,.dockClock,.dockWeather,.dockDeveloper,.dockPaste,.dockTerminal,.dockMetrics: false
        default: true
        }
    }
}

let secondaryText = Color.primary.opacity(0.68)
let surfaceColor = Color.primary.opacity(0.06)
let settingsAccent = Color(nsColor: NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
        return NSColor(srgbRed: 0.73, green: 0.66, blue: 1, alpha: 1)
    }
    return NSColor(srgbRed: 0.33, green: 0.22, blue: 0.76, alpha: 1)
})
private let rule = Color.primary.opacity(0.10)

/// The groups and rows that every settings page is built of.
protocol SettingsPart: View {}
extension SettingsPart {
    func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 12).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPaint.group, in:.rect(cornerRadius:10))
    }

    var divider: some View { rule.frame(height: 0.5) }

    func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold))
            .padding(.leading, 12).padding(.top, 3).accessibilityAddTraits(.isHeader)
    }

    func row<Control: View>(_ title: String, _ subtitle: String? = nil,
                            @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control()
        }.padding(.vertical, 9).frame(minHeight: 52)
    }

    func toggle(_ title: String, _ value: Binding<Bool>, _ detail: String? = nil) -> some View {
        row(title, detail) {
            Toggle(title, isOn: value).labelsHidden().accessibilityLabel(title).controlSize(.small)
        }
    }

    @MainActor func accessibilityRequest(_ tray: MenuBarIcons, detail: String) -> some View {
        group {
            row(tr("Універсальний доступ", "Accessibility"), detail) {
                Button(tr("Дозволити…", "Allow…")) { tray.ask(thenShow: false) }
            }
            divider
            Text(tr("Перетягни цю копію в список «Універсальний доступ» і ввімкни її.",
                    "Drag this copy into the Accessibility list and turn it on."))
                .font(.system(size: 12)).foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
            AccessAppTile(app: tray.accessApp)
            HStack {
                Button(tr("Показати у Finder", "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([tray.accessApp.url])
                }
                Spacer()
                Button(tr("Перевірити ще раз", "Check again"), action: tray.refresh)
            }.padding(.vertical, 10)
        }
    }
}

struct SettingsView: SettingsPart {
    @ObservedObject var hub: Hub
    @ObservedObject var tray: MenuBarIcons
    @ObservedObject private var updates = AppUpdates.shared
    private var page: SettingsPage { hub.settingsPage }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var navigation = SettingsNavigation()
    @State private var expanded = true
    @State private var confirmingReset = false
    private var animated: Bool { !reduceMotion && hub.options.behavior.animations }
    @State private var edit: PreviewEdit?
    @State private var photoFailed = false
    @State private var showingApps = false

    var body: some View {
        HStack(spacing: 0) {
            if expanded {
                SettingsSidebar(page:$hub.settingsPage,language:$hub.language,animated:animated,expanded:$expanded)
                    .transition(.move(edge:.leading).combined(with:.opacity))
                    .overlay(alignment:.trailing) { SettingsPaint.line.frame(width:0.5) }
            }
            VStack(spacing:0) {
                SettingsToolbar(page:$hub.settingsPage,navigation:$navigation,expanded:$expanded,motion:animated)
                ScrollView {
                    VStack(alignment:.leading,spacing:0) {
                        SettingsIntroduction(page:page).padding(.bottom,25)
                        VStack(alignment:.leading,spacing:14) {
                            pageContent
                        }
                        footer.padding(.top,24)
                    }
                    .frame(maxWidth:894).frame(maxWidth:.infinity)
                    .padding(.horizontal,28).padding(.bottom,24)
                }
                .id(page)
                .transition(.opacity)
            }
            .animation(animated ? .easeOut(duration:0.14):nil,value:page)
        }
        .id(hub.language)
        .onChange(of:page) { previous,next in
            edit = nil
            navigation.changed(previous,next)
        }
        .task(id:edit) {
            guard let edit,!edit.held else { return }
            do { try await Task.sleep(for:.milliseconds(950)) } catch { return }
            if self.edit == edit { self.edit = nil }
        }
        .ignoresSafeArea()
        .background(SettingsPaint.window.ignoresSafeArea())
        .font(.system(size:13,weight:.medium))
        .tint(SettingsPaint.accent).toggleStyle(.switch)
        .environment(\.locale,hub.language.locale)
    }

    @ViewBuilder private var pageContent:some View {
        switch page {
        case .appearance: appearance
        case .compact: compact
        case .popups: PopupSettings(hub: hub, tray: tray)
        case .tabs: TabsSettings(hub: hub)
        case .behavior: behavior
        case .home: home
        case .access: AccessPreferences(hub:hub,tray:tray)
        case .dock,.dockDisplays,.dockSpaces: DockSettings(hub:hub,store:hub.dock,section:page)
        case .dockMotion: WindowSettings(store:hub.dock,motionPage:true)
        case .dockWorkshop: DockWorkshop(hub:hub,store:hub.dock)
        case .dockPets: DockPets(store:hub.dock)
        case .dockCalendar,.dockClock,.dockWeather,.dockDeveloper,.dockTerminal,.dockMetrics,.dockPaste:
            WidgetPreferences(hub:hub,store:hub.dock,page:page)
        case .dockThemes: DockThemeSettings(hub:hub,store:hub.dock)
        case .dockWidgets: DockGallery(hub:hub,store:hub.dock)
        case .windows: WindowSettings(store:hub.dock,input:hub.inputSafety)
        case .media: MediaSettings(hub: hub, catalog: hub.apps)
        case .shots: ShotSettings(hub: hub, shots: hub.shots)
        case .bubble: BubbleSettings(hub: hub)
        case .agents: AgentSettings(hub: hub, agents: hub.agents)
        case .menuBar: menuBar
        case .about: about
        }
    }

    private var footer:some View {
        HStack {
            if page != .about {
                Label(tr("Зміни зберігаються автоматично","Changes are saved automatically"),systemImage:"checkmark.circle")
                    .font(.system(size:11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if page.canReset {
            Button { confirmingReset = true } label: {
                Label(tr("Скинути", "Reset"), systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(surfaceColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .confirmationDialog(tr("Скинути налаштування розділу «\(page.title)»?",
                                   "Reset “\(page.title)” to its defaults?", "Сбросить настройки раздела «\(page.title)»?"),
                                isPresented: $confirmingReset, titleVisibility: .visible) {
                Button(tr("Скинути", "Reset"), role: .destructive, action: reset)
                Button(tr("Скасувати", "Cancel"), role: .cancel) {}
            }
            .help(tr("Відновити початкові значення цього розділу", "Restore defaults for this section"))

            }
        }.padding(.horizontal,12)
    }

    private func reset() {
        edit = nil
        switch page {
        case .appearance: hub.options.appearance = .init()
        case .compact:
            // The volume has its switch among the popups.
            let volume = hub.options.compact.volume
            hub.options.compact = .init()
            hub.options.compact.volume = volume
        case .popups:
            let usual = PanelOptions.Compact()
            hub.options.popups = .init()
            (hub.options.compact.volume, hub.options.compact.airpods) = (usual.volume, usual.airpods)
            (hub.options.compact.power, hub.options.compact.downloads) = (usual.power, usual.downloads)
            hub.options.agents.cards = PanelOptions.Agents().cards
        case .tabs: hub.options.tabs = .init()
        case .behavior: hub.options.behavior = .init()
        case .home: hub.options.home = .init()
        case .dock,.dockThemes,.windows,.dockDisplays,.dockMotion,.dockPets,.dockWorkshop: hub.dock.reset(page)
        case .access,.dockWidgets,.dockSpaces,.dockClock,.dockCalendar,.dockWeather,.dockDeveloper,.dockTerminal,.dockMetrics,.dockPaste: break
        case .media: hub.options.media = .init()
        case .shots: hub.options.shots = .init();hub.studio.options = .init();hub.studio.defaults.removeObject(forKey:"studio.film.folder")
        case .bubble: hub.options.bubble = .init()
        case .agents: hub.options.agents = .init()
        case .menuBar:
            tray.resetPins()
            hub.quick.reset()
            hub.options.menuBar = .init()
        case .about: break
        }
    }

    private func liveSlider(_ field: PreviewField) -> some View {
        let value = $hub.options[dynamicMember: field.key]
        return row(field.title) {
            LiveSlider(field: field, value: value, edit: $edit)
            Text(field.label(value.wrappedValue)).monospacedDigit().foregroundStyle(settingsAccent)
                .frame(width: 62, alignment: .trailing)
        }
    }

    private var appearance: some View {
        Group {
            NotchPreview(hub: hub, edit: edit)
            group {
                liveSlider(.size)
                HStack(spacing: 7) {
                    ForEach([85, 100, 115, 130], id: \.self) { percent in
                        let selected = hub.options.appearance.percent == Double(percent)
                        Button {
                            hub.options.appearance.percent = Double(percent)
                            edit = PreviewEdit(field: .size, held: false, value: Double(percent))
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.fill")
                                    .resizable().frame(width: CGFloat(percent) * 0.155, height: CGFloat(percent) * 0.066)
                                Text("\(percent)%").monospacedDigit()
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .foregroundStyle(selected ? settingsAccent : secondaryText)
                            .background(selected ? settingsAccent.opacity(0.15) : surfaceColor, in: .rect(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? settingsAccent : .clear))
                        }.buttonStyle(SoftAction()).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.bottom, 12)
            }
            group {
                if LiquidGlass.available {
                    row(tr("Матеріал", "Material"), hub.options.appearance.glass
                        ? tr("Панель просвічує, а вгорі зливається з камерою.", "The panel shows what is behind it and blends into the camera at the top.") : nil) {
                        Picker(tr("Матеріал", "Material"), selection: $hub.options.appearance.glass) {
                            Text(tr("Рідке скло", "Liquid Glass")).tag(true)
                            Text(tr("Чорний", "Black")).tag(false)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 196)
                    }
                    divider
                }
                liveSlider(.corner)
                divider
                liveSlider(hub.options.appearance.isGlass ? .shade : .opacity)
            }
        }
    }

    private var compact: some View {
        Group {
            NotchPreview(hub: hub, compact: true, edit: edit)
            group {
                toggle(tr("Значки обабіч камери", "Icons beside the camera"), $hub.options.compact.icons,
                       tr("Коли музика не грає, видно значок Notchly й кількість файлів.", "Show the Notchly icon and file count when music is idle."))
                divider
                toggle(tr("Живий хом’як", "Live hamster"), $hub.options.compact.liveHamster,
                       tr("Реагує на музику, запитання та виконані завдання. В «Огляді» його можна додати як окремий блок.",
                          "Reacts to music, questions and finished tasks. Add the Hamster block in Home to keep it in the panel."))
                divider
                liveSlider(.width)
            }
            group {
                toggle(tr("Музика біля камери", "Music beside the camera"), $hub.options.compact.music,
                       tr("Під час відтворення натисни на обкладинку, щоб відкрити плеєр.",
                          "Click the cover during playback to open the player."))
                divider
                toggle(tr("Анімація звукової хвилі", "Animate waveform"), $hub.options.compact.wave)
                    .disabled(!hub.options.compact.music)
                    .opacity(hub.options.compact.music ? 1 : 0.45)
                divider
                row(tr("Джерела й вигляд хвилі", "Sources and waveform")) {
                    Button(tr("Налаштувати медіа…", "Customize Media…")) { hub.settingsPage = .media }
                }
            }
            group {
                toggle(tr("Заряд AirPods", "AirPods charge"), $hub.options.compact.airpods,
                       tr("Картка з’являється, коли навушники підключились або сідають. Поки музика не грає, заряд видно біля камери.",
                          "A card appears when they connect or run low. The charge stays beside the camera while no music is playing."))
                divider
                row(tr("Анімація зарядки", "Charging animation"),
                    tr("Картка з’являється, коли під’єднуєш зарядку.", "A card appears when you connect a charger.")) {
                    Button(tr("Показати", "Preview")) {
                        hub.showCard(.power(hub.power.state ?? PowerState(level: PowerSystem.level() ?? 64)))
                    }.controlSize(.small)
                    Toggle(tr("Анімація зарядки", "Charging animation"), isOn: $hub.options.compact.power).labelsHidden().controlSize(.small)
                }
                divider
                toggle(tr("Завантаження з браузера", "Browser downloads"), $hub.options.compact.downloads,
                       tr("Прогрес видно біля камери. Останні шість файлів самі з’являються у «Файлах».",
                          "The progress stays beside the camera. The last six files appear in Files by themselves."))
                divider
                row(tr("Гучність, яскравість і картки", "Volume, brightness and cards"),
                    tr("Де та як показувати індикатори, стиль і тривалість карток.", "Choose the screen edge, style and duration for indicators.")) {
                    Button(tr("Налаштувати…", "Customize…")) { hub.settingsPage = .popups }
                }
            }
        }
    }

    private var behavior: some View {
        Group {
            group {
                toggle(tr("Показувати чолку у спокої","Show the idle notch","Показывать чёлку в покое"),
                       $hub.options.behavior.showsIdleNotch,
                       tr("Коли панель прихована, викликай її з меню, Dock або клавіатури. Індикатори працюють окремо.",
                          "Open the hidden panel from the menu, Dock or keyboard. Indicators work independently.",
                          "Скрытую панель можно открыть из меню, Dock или с клавиатуры. Индикаторы работают отдельно."))
                divider
                row(tr("Початкова вкладка", "Start page")) {
                    Picker(tr("Початкова вкладка", "Start page"), selection: $hub.options.behavior.startPage) {
                        Text(tr("Остання відкрита", "Last opened")).tag(SectionID?.none)
                        ForEach(hub.options.tabs.visible, id: \.self) { item in
                            Text(item.title).tag(Optional(item))
                        }
                    }.labelsHidden().frame(width: 191)
                }
                divider
                toggle(tr("Анімації панелі", "Panel animations"), $hub.options.behavior.animations,
                       tr("Також враховується системне зменшення руху.", "Respects Reduce Motion in macOS."))
                divider
                toggle(tr("Вібрація", "Vibration"), $hub.options.behavior.haptics,
                       tr("Трекпад відгукується на наведення або клацання по чолці, появу бульбашки й перетягування файлу на неї.",
                          "Feel a tap when you hover over or click the notch, summon the bubble or drag a file over it."))
            }
            group {
                toggle(tr("Відкривати наведенням", "Open on hover"), $hub.options.behavior.hover)
                    .disabled(!hub.options.behavior.showsIdleNotch)
                divider
                liveSlider(.opening)
                    .disabled(!hub.options.behavior.showsIdleNotch || !hub.options.behavior.hover).opacity(hub.options.behavior.hover && hub.options.behavior.showsIdleNotch ? 1 : 0.45)
                divider
                liveSlider(.closing)
            }
        }
    }

    private var home: some View {
        Group {
            NotchPreview(hub: hub, edit: edit)
            group {
                HStack(alignment: .firstTextBaseline) {
                    Text(tr("Що показувати", "What to show")).font(.system(size: 13.5, weight: .medium))
                    Spacer()
                    Text(tr("До п’яти блоків", "Up to five parts")).font(.system(size: 12)).foregroundStyle(secondaryText)
                }.padding(.top, 11)
                HStack(spacing: 8) { ForEach(HomeBlock.allCases, id: \.self) { HomeBlockTile(home: $hub.options.home, block: $0) } }.padding(.top, 9).padding(.bottom, 12)
                if hub.agentCount == 0, hub.options.home.blocks.contains(.agents), let other = hub.homeBlocks.first(where: { !hub.options.home.blocks.contains($0) }) {
                    Text(tr("ШІ-агентів на цьому Mac поки немає, тому замість лімітів видно «\(other.title)».", "There are no AI agents on this Mac yet, so “\(other.title)” takes the place of their limits.", "На этом Mac ещё нет ИИ-агентов. Вместо лимитов показывается «\(other.title)»."))
                        .font(.system(size: 12)).foregroundStyle(secondaryText).padding(.bottom, 12)
                }
            }
            group {
                Text(tr("Програми", "Apps")).font(.system(size: 13.5, weight: .medium)).padding(.top, 11)
                let shown = min(PanelOptions.Home.places, hub.options.home.apps.count + 1)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: PanelOptions.Home.places)) {
                    ForEach(0..<shown, id: \.self) { HomeAppTile(hub: hub, catalog: hub.apps, index: $0) }
                }.padding(.top, 9).padding(.bottom, 13)
            }
            clock
        }
    }

    private var menuBar: some View {
        Group {
            MenuBarPreview(monitor: hub.monitor, tray: tray, options: hub.options.menuBar, animated: animated)
                .onAppear(perform: tray.refresh)
            MenuBarDesign(options: $hub.options.menuBar)
            group {
                row(tr("Сон і швидкі дії","Awake and quick controls","Сон и быстрые действия"),
                    tr("Правий клік по значку відкриває панель. ⌥-клік повторює останній таймер або зупиняє режим.",
                       "Right-click the icon to open controls. Option-click to repeat the last timer or stop.",
                       "Правый клик по значку открывает панель. ⌥-клик повторяет последний таймер или выключает режим.")) {
                    Button(action: hub.showAwake) {
                        Label(tr("Налаштувати","Configure","Настроить"),systemImage:"cup.and.saucer.fill")
                    }
                }
            }
            group {
                toggle(tr("Сховати значки", "Hide menu bar icons"), $hub.options.menuBar.hidesIcons,
                       tray.modern
                       ? tr("Вибери, які значки перенести під стрілку біля Notchly. Усі значки однієї програми переміщуються разом.",
                            "Choose which icons go under the arrow next to Notchly. Icons from the same app move together.")
                       : tr("Натисни «Показати» й перетягни значки з ⌘ ліворуч від розділювача.",
                            "Click Show and ⌘-drag icons to the left of the divider."))
                if hub.options.menuBar.hidesIcons {
                    if tray.modern {
                        divider
                        toggle(tr("Залишати значки схованими з мікрофоном", "Keep icons hidden during microphone use"),
                               $hub.options.menuBar.hideDuringMicrophone,
                               tr("Блакитна крапка біля стрілки замінює системний індикатор мікрофона. Якщо крапку не видно, усі значки повернуться.",
                                  "A blue dot next to the arrow replaces the system microphone badge. If the dot isn’t visible, all icons return."))
                    }
                    divider
                    row(tr("Сховані значки", "Hidden icons")) {
                        if tray.modern {
                            Button(tr("Вернути кнопку", "Restore button"), action: tray.restoreButton)
                                .help(tr("Відновити значок Notchly та зберегти вибір програм.",
                                         "Reattach Notchly without changing the selection."))
                        }
                        Button { showingApps = true } label: {
                            Label(tr("Відкрити", "Open popup"), systemImage: "chevron.down.circle.fill")
                        }.popover(isPresented: $showingApps) {
                            MenuBarPopup(tray: tray, hub: hub) { showingApps = false }
                        }
                    }
                    divider
                    row(tr("Вигляд вікна", "Popup style")) {
                        Picker(tr("Вигляд вікна", "Popup style"), selection: $hub.options.menuBar.style) {
                            ForEach(PanelOptions.MenuBar.Style.allCases, id: \.self) { style in
                                Text(style.title).tag(style)
                            }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 218)
                    }
                    if !tray.modern {
                        divider
                        row(tr("Показати значки на 30 секунд", "Reveal icons for 30 seconds"),
                            tr("Перетягни значок із ⌘ праворуч від розділювача, щоб залишити його вгорі.",
                               "Hold ⌘ and drag an icon right of the divider to keep it visible.")) {
                            Button(tray.revealed ? tr("Сховати", "Hide") : tr("Показати", "Show"), action: tray.reveal)
                        }
                        if tray.missingDivider || (!tray.revealed && tray.icons?.isEmpty != false) {
                            divider
                            row(tr("Положення розділювача", "Divider position")) {
                                Button(tr("Відновити", "Restore"), action: tray.restoreDivider)
                            }
                        }
                    }
                }
            }
            if hub.options.menuBar.hidesIcons {
                if tray.allowed {
                    heading(tray.modern ? tr("Значки у рядку меню", "Menu bar items") : tr("Сховані значки", "Hidden icons"))
                    MenuBarIconPicker(tray: tray, animated: animated)
                } else {
                    accessibilityRequest(tray, detail:
                        tr("Дозволь Notchly знаходити значки в рядку меню й відкривати їх за натисканням.",
                           "Allow Notchly to find your menu bar icons and open their menus."))
                }
                if tray.modern {
                    Text(tr("macOS може також сховати «Зосередження», поточне відтворення та значки програм поза /Applications. Коли працює камера, усі значки повертаються.",
                            "macOS may also hide Focus, Now Playing and icons from outside /Applications. All icons return while the camera is in use."))
                        .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 3)
                }
            }
            if !hub.options.menuBar.icon && !hub.options.menuBar.monitor {
                Text(tr("Панель можна відкрити через чолку або ⌃ ⌥ O.", "The notch and ⌃ ⌥ O still open the panel."))
                    .font(.system(size: 12)).foregroundStyle(secondaryText)
            }
        }
    }

    private var clock: some View {
        let style = hub.options.home.clock
        return group {
            Text(tr("Годинник", "Clock")).font(.system(size: 13.5, weight: .medium)).padding(.top, 11)
            HStack(spacing: 8) { ForEach(ClockStyle.allCases, id: \.self, content: clockTile) }
                .padding(.top, 9).padding(.bottom, 12)
            if style == .photo, let photo = hub.clockPhoto {
                divider
                row(tr("Своє фото", "Your photo"), tr("Notchly зберігає зменшену копію на цьому Mac.",
                                                      "Notchly keeps a small copy on this Mac.")) {
                    Button(tr("Інше фото…", "Choose another…"), action: choosePhoto)
                    Button { hub.setClockPhoto(nil) } label: { Image(systemName: "trash") }
                        .help(tr("Видалити фото з Notchly", "Remove the photo from Notchly"))
                        .accessibilityLabel(tr("Видалити фото", "Remove photo"))
                }
                if photo.size.width != photo.size.height {
                    divider
                    liveSlider(.photo)
                }
            }
            divider
            row(tr("Час і дата", "Time and date")) {
                Picker(tr("Формат часу", "Time format"), selection: $hub.options.home.twelveHour) {
                    Text(tr("24 год", "24 h")).tag(false)
                    Text(tr("12 год", "12 h")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 156).disabled(!style.hasDigits)
                Toggle(tr("Дата", "Date"), isOn: $hub.options.home.showDate).controlSize(.small).disabled(!style.hasDate)
            }
        }
        .alert(tr("Не вдалося відкрити це фото", "This photo couldn’t be opened"), isPresented: $photoFailed) {
            Button("OK") {}
        } message: {
            Text(tr("Вибери інший файл, наприклад JPEG, PNG або HEIC.", "Choose another file, such as JPEG, PNG or HEIC."))
        }
    }

    private func clockTile(_ style: ClockStyle) -> some View {
        let selected = hub.options.home.clock == style
        var sample = hub.options.home
        sample.clock = style
        return Button {
            if style == .photo && hub.clockPhoto == nil { choosePhoto() } else { hub.options.home.clock = style }
        } label: {
            VStack(spacing: 8) {
                Group {
                    if style == .photo && hub.clockPhoto == nil {
                        Image(systemName: "photo.badge.plus").font(.system(size: 20)).foregroundStyle(settingsAccent)
                            .frame(width: 62, height: 62)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                    } else {
                        HomeClock(options: sample, photo: hub.clockPhoto).foregroundStyle(.white).environment(\.colorScheme, .dark).scaleEffect(62 / ClockFace.side).frame(width: 62, height: 62)
                    }
                }
                Text(style.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(selected ? 1 : 0.8))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(selected ? settingsAccent.opacity(0.15) : surfaceColor, in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? settingsAccent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(SoftAction()).accessibilityLabel(style.title).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choosePhoto() {
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.image]
        dialog.prompt = tr("Вибрати", "Choose")
        dialog.message = tr("Вибери фото для годинника", "Choose a photo for the clock")
        let finish: (NSApplication.ModalResponse) -> Void = { result in
            guard result == .OK, let url = dialog.url else { return }
            Task {
                // Large photos take a moment to decode.
                let copy = await Task.detached(priority: .userInitiated) { ClockPhoto.copy(of: url) }.value
                if let copy { hub.setClockPhoto(copy) } else { photoFailed = true }
            }
        }
        if let window = NSApp.keyWindow { dialog.beginSheetModal(for: window, completionHandler: finish) }
        else { dialog.begin(completionHandler: finish) }
    }

    private var about: some View {
        Group {
            ZStack {
                Backdrop()
                VStack(spacing: 4) {
                    NotchlyMark(side: 66)
                    Text("Notchly").font(.system(size: 31, weight: .bold, design: .rounded))
                    Text("by xom9k").font(.system(size: 15, weight: .medium))
                }.foregroundStyle(.white).shadow(color: .black.opacity(0.42), radius: 7, y: 3)
            }.frame(height: 145).clipShape(.rect(cornerRadius: 16))
            group {
                row(tr("Версія ", "Version ") + VersionBadge.version) {
                    Button { updates.check() } label: {
                        Label(updates.buttonTitle, systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 14).frame(height: 29)
                            .foregroundStyle(.black).background(obLilac, in: Capsule())
                    }.buttonStyle(SoftAction()).disabled(!updates.canCheck && updates.available == nil)
                }
                divider
                toggle(tr("Автоматична перевірка", "Automatic update checks"),
                       Binding(get: { updates.automatic }, set: updates.setAutomatic),
                       tr("Щогодини. Ти обираєш, коли встановити оновлення.",
                          "Checks hourly. You choose when to install."))
                    .disabled(DockStore.preview)
            }
            SupportReportButton(hub:hub)
            group {
                row(tr("Відкрити або згорнути панель", "Toggle panel")) {
                    Text(hub.shortcut ? "⌃  ⌥  O" : tr("Рядок меню", "Menu bar")).foregroundStyle(settingsAccent)
                }
                divider
                row(advancedTitle) { Text("⌘  ,").foregroundStyle(settingsAccent) }
                divider
                row(tr("Згорнути панель", "Collapse panel")) { Text("Esc").foregroundStyle(settingsAccent) }
            }
            group {
                row(tr("Гортати сторінки", "Turn the pages"), tr("Або двома пальцями по трекпаду. Клавіатура працює після ⌃ ⌥ O чи кліку по панелі.", "Or with two fingers on the trackpad. The keyboard works after ⌃ ⌥ O or a click on the panel.")) { Text("←  →").foregroundStyle(settingsAccent) }
                divider
                row(tr("Переходити між кнопками й натискати їх", "Move between buttons and press them")) { Text("↑  ↓  ←  →  ↩").foregroundStyle(settingsAccent) }
                divider
                row(tr("Відкрити сторінку за номером", "Open a page by its number")) { Text("⌘ 1 … ⌘ \(NavPill.pages(hub).count)").foregroundStyle(settingsAccent) }
                divider
                row(tr("Попередня або наступна пісня", "Previous or next song")) { Text("⌘ ←  ⌘ →").foregroundStyle(settingsAccent) }
                divider
                row(tr("Пауза або вибір файлу", "Pause, or select a file")) { Text(tr("Пробіл", "Space")).foregroundStyle(settingsAccent) }
            }
            group {
                let shots = hub.options.shots
                ForEach(Array([(tr("Зняти область або вікно", "Capture an area or a window"), shots.area), (tr("Зняти весь екран", "Capture the whole screen"), shots.screen),
                               (tr("Скопіювати текст з екрана", "Copy text on the screen"), shots.words)].enumerated()), id: \.offset) { index, item in
                    if index > 0 { divider }
                    row(item.0) { Text(item.1.isSet ? item.1.label.map(String.init).joined(separator: "  ") : "–").foregroundStyle(settingsAccent) }
                }
                divider
                row(tr("Інструменти на знімку", "Tools on a screenshot"), Mark.Kind.allCases.map { "\($0.key) \($0.title.lowercased())" }.joined(separator: "  ·  ")) { Text(verbatim: "↩  esc").foregroundStyle(settingsAccent) }
            }
        }
    }
}

/// The same static backdrop for each live preview. Gradients cost no offscreen blur passes.
struct Backdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.15, green: 0.11, blue: 0.21), Color(red: 0.08, green: 0.10, blue: 0.19)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(RadialGradient(colors: [.indigo.opacity(0.78), .clear],
                                    center: .topTrailing, startRadius: 0, endRadius: 450))
            .overlay(RadialGradient(colors: [.orange.opacity(0.50), .clear],
                                    center: .bottomLeading, startRadius: 0, endRadius: 360))
    }
}

private struct NotchPreview: View {
    @ObservedObject var hub: Hub
    var compact = false
    var edit: PreviewEdit? = nil

    var body: some View {
        let appearance = hub.options.appearance
        let content = CGSize(width: HomeBlock.width(of: hub.homeBlocks, agents: hub.agentCount), height: SectionID.overview.contentHeight)
        let base = SectionID.panel(around: content), size = compact ? hub.smallSize : appearance.size(around: content)
        ZStack(alignment: .top) {
            Backdrop()
            GeometryReader { proxy in
                if compact {
                    CompactStrip(hub: hub, player: hub.player, shelf: hub.shelf, airpods: hub.airpods, downloads: hub.downloads)
                        .frame(width: size.width, height: size.height)
                        .background(.black).clipShape(Island(radius: 14))
                        .scaleEffect(1.15, anchor: .top)
                        .frame(maxWidth: .infinity, alignment: .top)
                } else {
                    let factor = min(0.71, (proxy.size.width - 24) / (base.width * PanelOptions.Appearance.sizes.upperBound / 100))
                    let radius = appearance.corner * appearance.scale
                    let outline = Island(radius: radius)
                    VStack(spacing: 0) {
                        Overview(hub: hub).frame(width: content.width, height: content.height).padding(.top, SectionID.topHeight)
                            .frame(width: base.width, height: base.height, alignment: .top)
                            .scaleEffect(appearance.scale, anchor: .top)
                            .frame(width: size.width, height: size.height, alignment: .top)
                            .background(PanelFill(appearance: appearance)).clipShape(outline)
                            .overlay {
                                if edit?.field == .corner {
                                    outline.stroke(obLilac, lineWidth: 2 / factor).mask(alignment: .bottom) {
                                        HStack(spacing: 0) {
                                            Rectangle().frame(width: radius + 15)
                                            Spacer()
                                            Rectangle().frame(width: radius + 15)
                                        }.frame(height: radius + 3)
                                    }
                                }
                            }
                        NavPill(hub: hub, shelf: hub.shelf, downloads: hub.downloads, keys: hub.keys, preview: true)
                            .scaleEffect(appearance.scale, anchor: .bottom).frame(width: hub.menuSize.width, height: hub.menuSize.height, alignment: .bottom)
                    }
                    .environment(\.tileLook, appearance.isGlass ? .clear : .black)
                    .scaleEffect(factor, anchor: .top)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                    Text("\(Int(size.width)) × \(Int(size.height)) pt").monospacedDigit()
                }
                .padding(.horizontal, 10).frame(height: 24)
                .background(.black.opacity(0.44), in: Capsule())
                Spacer()
                if let edit {
                    HStack(spacing: 6) {
                        Image(systemName: edit.field.symbol).foregroundStyle(settingsAccent)
                        Text(edit.field.title)
                        Text(edit.field.label(edit.value)).monospacedDigit().bold().foregroundStyle(settingsAccent)
                    }
                    .padding(.horizontal, 11).frame(height: 24)
                    .background(.black.opacity(0.74), in: Capsule())
                    .accessibilityHidden(true)
                }
            }
            .font(.system(size: 11, weight: .medium)).padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .frame(height: compact ? 126 : 196)
        .clipShape(.rect(cornerRadius: 16))
    }
}
