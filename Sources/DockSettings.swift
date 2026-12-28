import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WorkspacePicker: View {
    @ObservedObject var store: DockStore
    var body: some View {
        Picker(tr("Простір","Workspace"),selection:$store.options.selected) {
            ForEach(store.options.profiles) { p in Label(p.name,systemImage:p.symbol).tag(p.id) }
        }.labelsHidden().layoutPriority(1).onChange(of:store.options.selected) { _,_ in
            if !store.options.active.items.contains(where:{ $0.id == store.editing }) { store.editing = nil }
        }
    }
}

struct DockSettings: SettingsPart {
    let hub: Hub
    @ObservedObject var store: DockStore
    var section: SettingsPage = .dock
    @State private var removeProfile: UUID?
    @State private var link = ""
    @State private var showLink = false
    @State private var overDrop = false
    @State private var tour = false
    @State private var replaceDock = false
    @State private var confirmLanding = false
    @State private var renaming = false
    @State private var choosingApps = false
    @State private var managingApps = false
    @StateObject private var listener = KeyListener()
    @State private var name = ""
    @State private var screens = NSScreen.screens
    private var profile: DockProfile { store.options.active }
    private var selected: UUID { profile.id }

    var body: some View {
        if section == .dockDisplays { displayControls }
        else if section == .dockSpaces { workspaces }
        else {
            generalControls
            geometryControls
            behaviorControls
            group {
                row(tr("Програми й файли","Apps and files","Программы и файлы"),profile.name) {
                    Button(SettingsPage.dockSpaces.title) { hub.settingsPage = .dockSpaces }
                    Button(SettingsPage.dockWidgets.title) { hub.settingsPage = .dockWidgets }
                }
            }
        }
    }

    @ViewBuilder private var generalControls:some View {
        group {
            row(tr("Показувати Dock","Show Dock"),tr("Перетягни сюди програми або файли. Натисни на роздільник, щоб змінити простір.",
                "Drag apps or files here. Click a divider to switch workspaces.",
                "Перетащи сюда программы или файлы. Нажми на разделитель, чтобы сменить раздел.")) {
                Button { tour = true } label: { Image(systemName:"questionmark.circle").font(.system(size:15)) }
                    .buttonStyle(.plain).help(tr("Короткий огляд","Quick tour"))
                Toggle("Dock",isOn:$store.options.enabled).labelsHidden().controlSize(.small)
            }
            if store.options.enabled {
                divider
                toggle(tr("Сховати системний Dock","Hide the macOS Dock","Скрыть системный Dock"),Binding(
                    get:{ store.options.flag("dock.system") },
                    set:{ hide in
                        if hide { replaceDock = true }
                        else { store.options.setFlag("dock.system",false) }
                    }),
                    tr("До вимкнення панелі або виходу з Notchly.",
                       "Until you turn off the bar or quit Notchly.",
                       "До отключения панели или выхода из Notchly."))
                if store.options.flag("dock.system") {
                    divider
                    toggle(tr("Згортати вікна у значки Notchly","Minimize into Notchly icons","Сворачивать окна в значки Notchly"),
                           Binding(get:{ store.options.nativeMinimize },set:{ enabled in
                               if enabled { confirmLanding = true }
                               else { store.options.setFlag("dock.nativeMinimize",false) }
                           }),landingDescription)
                    divider
                    toggle(tr("Ховати й після перезапуску","Hide it again after a restart","Скрывать и после перезапуска"),store.flagBinding("dock.system.keep"),
                           tr("Якщо Notchly закрилась аварійно, системний Dock лишиться на місці.",
                              "If Notchly quit unexpectedly, the macOS Dock stays in place.",
                              "Если Notchly закрылась аварийно, системный Dock останется на месте."))
                }
            }
            if let message = store.message { Text(message).font(.callout).padding(.bottom,8) }
        }
        .sheet(isPresented:$tour) { DockTour(hub:hub,store:store,studio:hub.studio) }
        .alert(tr("Підлаштувати Dock macOS під Notchly?","Fit the macOS Dock to Notchly?","Подстроить Dock macOS под Notchly?"),isPresented:$confirmLanding) {
            Button(tr("Скасувати","Cancel","Отмена"),role:.cancel) {}
            Button(tr("Сумістити","Match icons","Совместить")) { store.options.setFlag("dock.nativeMinimize",true) }
        } message: {
            Text(tr("Notchly залишиться по центру зі звичним порядком значків. Програма збереже копію закріплень і тимчасово змінить ряд прихованого Dock на основному дисплеї. Після зміни розкладки Dock може перезапуститися.",
                    "Notchly stays centered and keeps your icon order. It backs up your pins and temporarily adjusts the hidden macOS Dock to match the main display. Layout changes may restart the system Dock.",
                    "Notchly останется по центру с привычным порядком значков. Программа сохранит копию закреплений и временно подстроит скрытый Dock под основной дисплей. При изменении раскладки системный Dock может перезапуститься."))
        }
        .alert(tr("Сховати системний Dock?","Hide the macOS Dock?","Скрыть системный Dock?"),isPresented:$replaceDock) {
            Button(tr("Скасувати","Cancel","Отмена"),role:.cancel) {}
            Button(tr("Сховати","Hide","Скрыть")) { store.options.setFlag("dock.system",true) }
        } message: {
            Text(tr("Notchly тимчасово змінить автоприховування, затримку й розмір значків, а потім перезапустить Dock. Закріплені програми залишаться на місці.",
                    "Notchly temporarily changes auto-hide, its delay and the icon size, then restarts the macOS Dock. Pinned apps stay in place.",
                    "Notchly временно изменит автоскрытие, задержку появления и размер значков, затем перезапустит системный Dock. Закреплённые приложения останутся на месте."))
        }
    }

    private var landingDescription:String {
        switch store.nativeStatus {
        case .off:
            return tr("Жовта кнопка та ⌘M. Системна анімація без запису екрана.",
                      "Yellow button and ⌘M. Native animation without Screen Recording.",
                      "Жёлтая кнопка и ⌘M. Системная анимация без записи экрана.")
        case .access:
            return tr("Для позицій значків потрібен Універсальний доступ.",
                      "Accessibility is needed to read icon positions.",
                      "Для чтения позиций значков нужен «Универсальный доступ».")
        case .otherEdge:
            return tr("Вибери той самий край, що й у Dock macOS на основному дисплеї.",
                      "Use the same edge as the macOS Dock on the main display.",
                      "Выбери тот же край, что у Dock macOS на основном дисплее.")
        case .measuring:
            return tr("Перевіряємо позиції значків…","Checking icon positions…","Проверяем позиции значков…")
        case .unavailable:
            return tr("Не вдалося сумістити ряд. Залишили твою розкладку.",
                      "Couldn’t match the row. Your layout is still in use.",
                      "Не удалось совместить ряд. Сохранили твою раскладку.")
        case let .matched(count,total):
            return tr("Суміщено \(count) з \(total) значків. Жовта кнопка та ⌘M працюють через macOS.",
                      "Matched \(count) of \(total) icons. macOS handles the yellow button and ⌘M.",
                      "Совмещено \(count) из \(total) значков. Жёлтую кнопку и ⌘M обрабатывает macOS.")
        }
    }

    @ViewBuilder private var workspaces:some View {
        DockHero(hub:hub,store:store)
        if let message = store.message { Text(message).font(.callout).foregroundStyle(.orange) }
        heading(tr("Робочий простір","Workspace"))
        group {
            workspaceControls
            divider
            entries
            divider
            workspaceKey
        }
        if let id = store.editing,let item = profile.items.first(where:{ $0.id == id }) {
            DockEntryEditor(store:store,profile:selected,entry:item).id(id)
        }
        DockAvailability(store:store,hub:hub)
    }

    private var workspaceKey:some View {
        let id = selected
        let key = store.options.spaceShortcut(id)
        let taken = store.spaceConflicts.contains(id) || (key.isSet && key.belongsToSystem)
        let message = taken ? tr("Ця комбінація зайнята. Вибери іншу.","Shortcut in use. Choose another.","Сочетание занято. Выбери другое."):
            tr("Перехід на дисплеї під курсором, коли Dock увімкнено.",
               "Switch on the display under the pointer when the Dock is on.",
               "Переключает раздел на экране под курсором, пока Dock включён.")
        return row(tr("Перейти до розділу","Switch to this workspace","Открыть этот раздел"),message) {
            KeyRecorder(combo:Binding(get:{store.options.spaceShortcut(id)},set:{ combo in
                if !store.options.setSpaceShortcut(combo,for:id) {
                    store.notify(tr("Ця комбінація зайнята. Вибери іншу.","Shortcut in use. Choose another.","Сочетание занято. Выбери другое."))
                }
            }),name:.selectWorkspace,listener:listener)
        }.id(id)
    }

    private var workspaceControls: some View {
        HStack(spacing:9) {
            WorkspacePicker(store:store)
            Button { name = profile.name; renaming = true } label: { Image(systemName:"pencil") }
                .help(tr("Перейменувати","Rename")).popover(isPresented:$renaming) {
                    HStack {
                        Menu {
                            ForEach(["house.fill","briefcase.fill","paintpalette.fill","star.fill","gamecontroller.fill","film.fill",
                                     "chevron.left.forwardslash.chevron.right","cup.and.saucer.fill","book.fill","moon.stars.fill",
                                     "hammer.fill","heart.fill","person.fill","graduationcap.fill","headphones","camera.fill"],id:\.self) { symbol in
                                Button { store.options.active.symbol = symbol } label:{ Image(systemName:symbol) }
                            }
                        } label:{ Image(systemName:profile.symbol) }.fixedSize()
                        TextField(tr("Назва","Name"),text:$name).frame(width:165)
                        Button(tr("Готово","Done")) { store.changeProfile(selected) { $0.name = name }; renaming = false }.keyboardShortcut(.defaultAction)
                    }.padding(14)
                }
            Spacer()
            Menu {
                ForEach(DockTemplate.allCases,id:\.self) { t in
                    Button { store.options.create(t,applications:t == .empty ? []:DockStore.apps.filter { FileManager.default.fileExists(atPath:$0) }) }
                        label: { Label(t.title,systemImage:t.symbol) }
                }
                Divider()
                Button(tr("Імпорт із системного Dock","Import from macOS Dock"),action:store.importDock)
                Button(tr("Дублювати цей простір","Duplicate this workspace")) { store.options.duplicate() }
            } label: { Label(tr("Створити","New"),systemImage:"plus") }.fixedSize()
            Button { removeProfile = selected } label: { Image(systemName:"trash") }
                .disabled(store.options.profiles.count <= 1)
                .help(tr("Видалити простір","Delete workspace"))
                .confirmationDialog(tr("Видалити «\(profile.name)»?", "Delete “\(profile.name)”?", "Удалить раздел «\(profile.name)»?"),
                                    isPresented:Binding(get:{ removeProfile != nil },set:{ if !$0 { removeProfile = nil } }),
                                    titleVisibility:.visible,presenting:removeProfile) { id in
                    Button(tr("Видалити","Delete"),role:.destructive) { store.options.remove(id) }
                    Button(tr("Скасувати","Cancel"),role:.cancel) {}
                } message:{ _ in Text(tr("Програми та файли залишаться на Mac.","Apps and files will stay on this Mac.")) }
        }.padding(.vertical,12)
    }
    private var entries: some View {
        VStack(alignment:.leading,spacing:9) {
            if profile.items.isEmpty {
                Text(tr("Перетягни сюди файли або додай віджет.","Drop files here or add a widget."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity).frame(height:66)
            } else { DockItemsGrid(store:store,profile:profile) }
            HStack(spacing:8) {
                Button { choosingApps = true } label: { Label(tr("Програми","Apps"),systemImage:"plus") }
                    .sheet(isPresented:$choosingApps) { DockAppsPicker(store:store,apps:hub.apps,profile:selected) }
                Button { hub.settingsPage = .dockWidgets } label: { Label(tr("Віджети","Widgets"),systemImage:"square.grid.2x2") }
                Menu {
                    Button(tr("Додати файли або папки…","Add files or folders…")) { store.selectFiles() }
                    Button(tr("Вебпосилання…","Web link…")) { showLink = true }
                    Button(tr("Група","Group")) { let item = DockEntry(kind:.group); store.add(item); store.editing = item.id }
                    Button(tr("Роздільник","Divider")) { store.add(.init(kind:.divider)) }
                    Divider()
                    ForEach([FileManager.SearchPathDirectory.downloadsDirectory,.documentDirectory,.desktopDirectory,.applicationDirectory],id:\.self) { dir in
                        if let url = FileManager.default.urls(for:dir,in:dir == .applicationDirectory ? .localDomainMask:.userDomainMask).first {
                            Button(url.lastPathComponent) { store.drop([url]) }
                        }
                    }
                } label: { Image(systemName:"ellipsis") }.fixedSize()
                .popover(isPresented:$showLink) {
                    VStack(alignment:.leading) {
                        TextField("https://",text:$link).frame(width:255)
                        Button(tr("Додати в Dock","Add to Dock")) {
                            if let item = linkEntry { store.add(item); link = ""; showLink = false }
                        }.keyboardShortcut(.defaultAction).disabled(linkEntry == nil)
                    }.padding(16)
                }
                Spacer()
                Button(tr("Теми","Themes")) { hub.settingsPage = .dockThemes }
            }
        }.padding(.vertical,11)
            .background(.tint.opacity(overDrop ? 0.1:0),in:RoundedRectangle(cornerRadius:12))
            .onDrop(of:DockTransfer.accepted,isTargeted:$overDrop) { providers in
                DockTransfer.receive(providers,store:store,profile:selected)
            }
    }
    private var linkEntry: DockEntry? {
        URL(string:link.trimmingCharacters(in:.whitespacesAndNewlines)).flatMap { $0.isFileURL ? nil:DockEntry.from($0) }
    }

    /// The Dock on the display where its icons may become the biggest. The size is the same for all displays.
    private var measured: DockGeometry? {
        let shown = store.options.targetDisplays(screens.map { ($0.dockKey,$0.internalPanel) })
        return screens.filter { shown.contains($0.dockKey) }.map { store.geometry(on:$0,catalog:hub.apps) }.max { $0.largest < $1.largest }
    }
    /// The slider ends where icons stop to fit, so that every place on it is a size that people really get.
    @ViewBuilder private var sizeControls: some View {
        let now = measured, largest = now.map { Double($0.largest) } ?? DockOptions.sizes.upperBound, most = Int(largest)
        let size = tr("Розмір значків","Icon size"), length = tr("Максимальна довжина","Maximum length")
        row(size,largest < DockOptions.sizes.upperBound ? tr("Вміщаються до \(most) pt.","Up to \(most) pt fits.","Помещаются до \(most) pt."):nil) {
            DockSlider(title:size,value:Binding(get:{ min(store.options.size,largest) },set:{ store.options.size = $0 }),
                       range:DockOptions.sizes.lowerBound...largest,suffix:" pt")
        }
        divider
        row(length,(store.options.enabled ? now:nil).map { dock -> String in
            if dock.missing > 0 {
                return tr("Не вмістилося: \(dock.missing). Воно в меню «…» наприкінці.","\(dock.missing) didn’t fit and moved to the … menu.","Не поместилось: \(dock.missing). Оно в меню «…» в конце.")
            }
            let share = Int((dock.share*100).rounded(.up))
            return tr("Зараз Dock займає \(share)% краю. Якщо місця бракує, значки меншають.","The Dock takes \(share)% of the edge now. Icons shrink if space runs out.","Сейчас Dock занимает \(share)% края. Если места не хватает, значки уменьшаются.")
        }) { DockSlider(title:length,value:$store.options.length,range:0.35...1) }
    }

    /// In a narrow window the choices leave no room for the words, so they go below them.
    private var hoverControl: some View {
        let title = tr("Коли наводиш на іконку","When you point at an icon","При наведении на значок")
        let choices = Picker("",selection:$store.options.hovering) {
            Text(tr("Вимкнено","Off")).tag(DockHover?.none)
            ForEach(DockHover.allCases,id:\.self) { Text($0.title).tag(Optional($0)) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
        return ViewThatFits(in:.horizontal) {
            row(title) { choices }
            VStack(alignment:.leading,spacing:9) {
                Text(title).font(.system(size:13.5,weight:.medium))
                choices
            }.padding(.vertical,12).frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    @ViewBuilder private var geometryControls: some View {
        heading(tr("Положення та розмір","Position and size"))
        group {
            row(tr("Край екрана","Screen edge")) {
                Picker("",selection:$store.options.edge) {
                    ForEach(DockEdge.allCases,id:\.self) { side in Text(side.title).tag(side) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            divider
            sizeControls
            divider
            hoverControl
            if store.options.hovering != nil {
                divider
                let title = store.options.hover == .wave ? tr("Висота хвилі","Height of the wave","Высота волны"):tr("Збільшення","Magnification")
                row(title) { DockSlider(title:title,value:$store.options.magnification,range:0.05...1) }
            }
            divider
            toggle(tr("Автоматично ховати","Auto-hide"),$store.options.autoHide)
            if store.options.autoHide {
                divider; toggle(tr("Миттєва поява біля краю","Reveal immediately at the edge"),$store.options.immediate)
            }
            divider
            toggle(tr("Ховати поверх повноекранних програм","Hide in full screen","Скрывать в полноэкранном режиме"),$store.options.hideInFullScreen,
                   tr("Підведи курсор до краю екрана, щоб повернути панель.","Move the pointer to the screen edge to reveal it.","Подведи курсор к краю экрана, чтобы показать панель."))
            divider
            toggle(tr("Залишити місце для Dock","Reserve screen space","Оставлять место под Dock"),store.flagBinding("dock.reserve"),
                   tr("Підганяти розгорнуті вікна та плитки. Потрібен Універсальний доступ. Не працює з автоматичним приховуванням.",
                      "Fit maximized and tiled windows. Requires Accessibility and a visible Dock.",
                      "Подгонять развёрнутые и плиточные окна. Нужен Универсальный доступ. При автоскрытии место не резервируется."))
                .disabled(store.options.autoHide)
            if store.options.flag("dock.reserve") && !AXIsProcessTrusted() {
                Button(tr("Налаштувати доступ","Set up access","Настроить доступ")) { store.displaySettings(.access) }
                    .padding(.bottom,9)
            }
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
    }

    @ViewBuilder private var displayControls: some View {
        heading(tr("Дисплеї","Displays"))
        group {
            row(tr("Показувати на","Show on")) {
                Picker("",selection:Binding(get:{ store.options.displays },set:{ scope in
                    store.options.useDisplays(scope,connected:screens.map { ($0.dockKey,$0.internalPanel) })
                })) {
                    ForEach(DockScreens.allCases,id:\.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
                Button(tr("Визначити","Identify","Определить")) { DisplayNumbers.shared.show() }
            }
            if store.options.displays == .custom {
                divider
                toggle(tr("На нових екранах","Include new displays","На новых экранах"),Binding(
                    get:{ store.options.flag("newDisplay") },
                    set:{ flag in
                        var draft = store.options
                        draft.useDisplays(.custom,connected:screens.map { ($0.dockKey,$0.internalPanel) })
                        draft.setFlag("newDisplay",flag)
                        store.options = draft
                    }))
            }
            ForEach(screens,id:\.dockKey) { screen in
                if store.options.displays == .custom || store.options.shows(screen:screen.dockKey,main:screen == screens.first,builtIn:screen.internalPanel) {
                    divider
                    DockDisplayOptions(store:store,screen:screen)
                }
            }
            divider
            row(tr("Агенти внизу","Bottom agent activity")) {
                Picker("",selection:$store.options.agentDisplay) {
                    Text(tr("Разом із чолкою","Follow the notch")).tag(String?.none)
                    if let key = store.options.agentDisplay,!screens.contains(where:{ $0.dockKey == key }) {
                        Text(tr("Від’єднано · біля чолки","Disconnected · follow notch","Отключён · у чёлки")).tag(Optional(key))
                    }
                    ForEach(screens,id:\.dockKey) { s in Text(DisplayNumbers.name(s)).tag(Optional(s.dockKey)) }
                }.labelsHidden().frame(maxWidth:225)
            }
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
    }

    @ViewBuilder private var behaviorControls: some View {
        heading(tr("Вміст та поведінка","Contents and behavior"))
        group {
            let running = tr("Запущені програми","Running apps")
            row(running) {
                Button(tr("Керувати…","Manage…","Управлять…")) { managingApps = true }
                    .sheet(isPresented:$managingApps) {
                        DockRunningApps(store:store,catalog:hub.apps)
                            .onReceive(NSWorkspace.shared.publisher(for:\.runningApplications).receive(on:DispatchQueue.main)) { _ in
                                store.refreshManagedApps()
                            }
                    }
                Toggle(running,isOn:$store.options.showRunning).labelsHidden().accessibilityLabel(running).controlSize(.small)
            }
            if store.options.showRunning {
                divider
                toggle(tr("Програми рядка меню з відкритим вікном","Menu bar apps with open windows","Приложения строки меню с открытым окном"),
                       store.flagBinding("accessories"),
                       tr("Закріплені значки лишаються, коли вікно закривається.",
                          "Pinned icons stay after the window closes.","Закреплённые значки останутся после закрытия окна."))
            }
            divider; toggle(tr("Ставити запущені програми перед віджетами","Group running apps before widgets"),
                             Binding(get:{ store.options.flag("groupRunning") },set:{ store.options.setFlag("groupRunning",$0) }))
            divider; toggle(tr("Кнопка простору та улюбленця","Workspace and pet button"),
                             Binding(get:{ store.options.flag("workspaceButton",true) },set:{ store.options.setFlag("workspaceButton",$0) }))
            divider; toggle("Finder",$store.options.showFinder)
            divider; toggle(tr("Смітник","Trash"),$store.options.showTrash)
            if store.options.showTrash {
                divider
                toggle(tr("Стан Смітника","Trash status","Состояние Корзины"),store.flagBinding("trash.status"),
                       tr("Запитувати у Finder лише те, чи Смітник порожній. Потрібен дозвіл на автоматизацію.",
                          "Ask Finder only if the Trash is empty. Requires Automation access.",
                          "Узнавать у Finder, пуста ли Корзина. Требуется разрешение на автоматизацию."))
                if store.options.flag("trash.status"),store.trashUnavailable {
                    row(tr("Перевір доступ до Finder","Check Finder access","Проверь доступ к Finder")) {
                        Button(tr("Повторити","Retry")) { store.trash.check(retry:true) }
                    }
                }
            }
            divider; toggle(tr("Кнопка додавання","Add button"),$store.options.showAdd)
            divider; toggle(tr("Ховати активну програму повторним кліком","Click the active app to hide it"),$store.options.hideActive)
            divider; toggle(tr("Показувати вміст папок у Dock","Show folder contents in the Dock"),store.flagBinding("folderPopup",true))
            divider; toggle(tr("Підписи при наведенні","Labels on hover"),$store.options.showLabels)
            divider; toggle(tr("Значки сповіщень","Notification badges"),$store.options.showBadges)
            divider; toggle(tr("Берегти заряд","Save battery"),$store.options.energy,
                            tr("Призупиняти живі теми й рух тваринки під час роботи від батареї.",
                               "Pause scenes and companion animations when running on battery."))
        }
    }
}

struct DockSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var suffix = "%"
    /// Where the knob is while the mouse pulls it. It follows the hand, and only the setting goes in steps.
    @State private var pulled: Double?
    private var step: Double { suffix == "%" ? 0.01:1 }
    private func move(to place:Double) {
        var place = place
        if pulled != nil { pulled = place }
        // An arrow key moves the knob by a sixteenth of the way. That can be less than a step, but it should always do something.
        else if place != value,abs(place-value) < step/2 { place = value + (place > value ? step:-step) }
        $value.steps(of:step).wrappedValue = min(range.upperBound,max(range.lowerBound,place))
    }
    var body: some View {
        let stuck = range.upperBound <= range.lowerBound
        HStack(spacing:8) {
            Slider(value:Binding(get:{ pulled ?? value },set:move),in:range.lowerBound...(stuck ? range.lowerBound+1:range.upperBound)) {
                pulled = $0 && NSEvent.pressedMouseButtons & 1 != 0 ? value:nil
            }.disabled(stuck).accessibilityLabel(title).frame(maxWidth:186)
            Text("\(Int((value*(suffix == "%" ? 100:1)).rounded()))\(suffix)").monospacedDigit().frame(width:48,alignment:.trailing)
        // All sliders of a page are equally long, also beside long words.
        }.frame(maxWidth:245).layoutPriority(1)
    }
}

private struct DockDisplayOptions: View {
    @ObservedObject var store: DockStore
    let screen: NSScreen
    private var value: Binding<DockPlacement> {
        let key = screen.dockKey
        return Binding(get:{ store.options.locations[key] ?? DockPlacement(enabled:store.options.displays != .custom || store.options.flag("newDisplay")) },
                       set:{ store.options.locations[key] = $0 })
    }
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label(DisplayNumbers.name(screen),systemImage:screen.internalPanel ? "laptopcomputer":"display").lineLimit(1)
                Spacer()
                if store.options.displays == .custom { Toggle("",isOn:value.enabled).labelsHidden().controlSize(.small) }
            }
            HStack {
                Picker("",selection:value.profile) {
                    Text(tr("Активний простір","Current workspace")).tag(UUID?.none)
                    ForEach(store.options.profiles) { p in Text(p.name).tag(Optional(p.id)) }
                }
                Picker("",selection:value.edge) {
                    Text(tr("Загальний край","Default edge")).tag(DockEdge?.none)
                    ForEach(DockEdge.allCases,id:\.self) { Text($0.title).tag(Optional($0)) }
                }
            }.labelsHidden()
        }.padding(.vertical,10)
    }
}

struct DockEntryEditor: SettingsPart {
    @ObservedObject var store: DockStore
    let profile: UUID
    let entry: DockEntry
    private func field<T>(_ path: WritableKeyPath<DockEntry,T>) -> Binding<T> {
        Binding(get:{ entry[keyPath:path] },set:{ value in store.edit(entry.id,profile:profile) { $0[keyPath:path] = value } })
    }
    var body: some View {
        group {
            HStack(spacing:9) {
                Image(systemName:entry.glyph)
                if entry.kind != .divider {
                    var original: DockEntry { var item = entry; item.alias = ""; return item }
                    TextField(original.label,text:field(\.alias)).textFieldStyle(.roundedBorder)
                } else { Text(entry.label) }
                Spacer(minLength:4)
                Button { store.changeProfile(profile) { $0.step(entry.id,-1) } } label: { Image(systemName:"chevron.left") }
                    .disabled(store.options.active.items.first?.id == entry.id).help(tr("Ліворуч","Move left"))
                Button { store.changeProfile(profile) { $0.step(entry.id,1) } } label: { Image(systemName:"chevron.right") }
                    .disabled(store.options.active.items.last?.id == entry.id).help(tr("Праворуч","Move right"))
                Button {
                    store.changeProfile(profile) { $0.items.removeAll { $0.id == entry.id } }
                    store.editing = nil
                } label: { Image(systemName:"minus.circle") }.help(tr("Прибрати з Dock","Remove from Dock"))
                Button(tr("Готово","Done")) { store.editing = nil }
            }.padding(.vertical,11)
            if entry.kind == .application {
                divider
                row(tr("Значок","Icon"),entry.value) {
                    Button(tr("Змінити…","Change…")) { store.pickIcon(entry.value,profile:profile) }
                    if store.options.customIcons[entry.value] != nil || store.icons.stamp(entry.value,profile:store.options.active) != nil {
                        Button(tr("Скинути","Reset")) { store.icons.reset(entry.value,store:store,profile:profile) }
                    }
                }
                if let url = entry.url,let browser = DockBrowser(app:url) {
                    divider
                    BrowserPicker(store:store,profile:profile,entry:entry,browser:browser).id(entry.id)
                }
            }
            if entry.kind == .group {
                divider
                ForEach(entry.members,id:\.self) { path in
                    HStack {
                        Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1); Spacer()
                        Button { store.edit(entry.id,profile:profile) { $0.members.removeAll { $0 == path } } } label: { Image(systemName:"minus") }
                    }.padding(.vertical,4)
                }
                Button(tr("Додати файли, папки або програми…","Add files, folders or apps…")) {
                    store.selectMembers(entry.id,profile:profile)
                }.padding(.vertical,10)
            }
            if let widget = entry.widget {
                divider
                let title = tr("Ширина віджета","Widget width")
                row(title) { DockSlider(title:title,value:field(\.width),range:0.75...max(1,min(2,4/widget.span))) }
                DockWidgetConfiguration(store:store,entry:entry,profile:profile,widget:widget)
            }
        }
    }
}

struct DockTour: View {
    @ObservedObject var hub: Hub
    @ObservedObject var store: DockStore
    @ObservedObject var studio: StudioCenter
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    private func choice(_ label:String,_ icon:String,_ on:Binding<Bool>) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).foregroundStyle(Color(dock:0xd8c6ff)).frame(width:20)
            Text(label).lineLimit(1).minimumScaleFactor(0.78)
            Spacer(minLength:8)
            Toggle(label,isOn:on).labelsHidden().accessibilityLabel(label)
        }
    }
    private var cards: [(String,String,String)] {
        [
            ("rectangle.stack.fill",tr("З чого почати","Choose what to show","Что включить"),
             tr("Відкрий Notchly ще раз, щоб повернутись у параметри, навіть якщо все приховано.",
                "Open Notchly again to reach Settings even when all the panels are hidden.",
                "Чтобы вернуться в настройки, открой Notchly ещё раз. Это работает и со скрытыми панелями.")),
            ("dock.rectangle",tr("Один Dock, кілька просторів","One Dock, multiple workspaces"),
             tr("Вибери простір у меню Dock, щоб разом змінити програми, віджети й тему. Натисни на улюбленця для догляду.",
                "Switch apps, widgets and theme together in the Dock menu. Click a pet to take care of it.",
                "В меню Dock можно сменить приложения, виджеты и тему одним выбором раздела. Нажми на питомца, чтобы поиграть с ним.")),
            ("hand.draw.fill",tr("Твоє робоче місце","Your workspace"),
             tr("Перетягуй значки, щоб змінити їх порядок. Клік правою кнопкою відкриває швидкі дії.",
                "Drag icons to reorder them. Right-click any item for quick actions.")),
            ("rectangle.on.rectangle",tr("Вікна під рукою","Open windows"),
             tr("Увімкни ⌥Tab у розділі «Перемикач вікон». Утримуй ⌥ та натискай Tab. Відпусти ⌥ для переходу.",
                "Enable ⌥Tab in Window switcher, then hold Option and tap Tab to browse. Release Option to switch.")),
            ("bell.badge",tr("Вгорі або внизу","Top or bottom"),
             tr("У розділі «Індикатори» вибери, де показувати звук, яскравість, медіа, розкладку, агентів і картки.",
                "In Live Activities, choose where to show volume, brightness, playback, input sources, agents and cards.")),
            ("viewfinder",tr("Знімки та відео","Capture and edit","Снимки и видео"),
             tr("Вибери захоплення в меню Notchly або Dock. Для знімка вікна клацни його, для області потягни мишкою.",
                "Choose capture in the Notchly menu or Dock. Click a window or drag an area. Choose Studio to edit later.",
                "Открой захват из меню Notchly или Dock. Нажми на окно или выдели область. Отредактировать снимок позже можно в Studio."))
        ]
    }
    var body: some View {
        VStack(spacing:15) {
            ZStack {
                LinearGradient(colors:[Color(dock:0x34314a),Color(dock:0x19192a)],startPoint:.topLeading,endPoint:.bottomTrailing)
                if page == 0 {
                    VStack(spacing:10) {
                        choice(tr("Показувати чубчик","Show the idle notch","Показывать чёлку в покое"),
                               "macbook",$hub.options.behavior.showsIdleNotch)
                        choice("Dock","dock.rectangle",$store.options.enabled)
                        choice(tr("Клавіші захоплення","Studio shortcuts","Сочетания Studio"),"viewfinder",Binding(
                            get:{studio.options.shortcutsEnabled},set:{ studio.options.setFlag("shortcuts",$0) }))
                        choice("⌥ Tab","rectangle.on.rectangle",store.flagBinding("windows.switcher"))
                    }.toggleStyle(.switch).controlSize(.small).font(.system(size:13,weight:.medium))
                        .padding(.horizontal,22)
                } else {
                    DockSurface(theme:store.options.active.theme,animate:!reduce,backdrop:false)
                        .padding(.horizontal,30).frame(height:67)
                    if page == 1 {
                        DockFriend(kind:.hamster,time:0,side:50,curious:true,step:false)
                    } else {
                        Image(systemName:cards[page].0).font(.system(size:35,weight:.medium))
                            .foregroundStyle(store.options.active.theme.plateInk)
                    }
                }
            }.frame(height:151).clipShape(.rect(cornerRadius:20)).environment(\.colorScheme,.dark)
            Text(cards[page].1).font(.title2.bold()).multilineTextAlignment(.center)
            Text(cards[page].2).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(minHeight:62)
                .fixedSize(horizontal:false,vertical:true)
            HStack {
                Button(tr("Закрити","Close")) { dismiss() }.buttonStyle(.plain)
                Spacer()
                ForEach(cards.indices,id:\.self) { i in
                    Button { page = i } label: { Circle().fill(i == page ? Color.accentColor:.secondary.opacity(0.3)).frame(width:7,height:7).frame(width:14,height:19).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(cards[i].1)
                }
                Spacer()
                Button(page == cards.count-1 ? tr("Готово","Done"):tr("Далі","Next")) {
                    if page == cards.count-1 { dismiss() } else { page += 1 }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(23).frame(width:418)
    }
}
