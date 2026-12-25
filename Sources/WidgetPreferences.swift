import AppKit
import SwiftUI
import AVFoundation
import Contacts
import EventKit
import Speech

struct InputSafetySettings: SettingsPart {
    @ObservedObject var input:InputSafety
    private var detail:String {
        if input.gate.settings {
            return tr("Поки Системні параметри попереду, клавішами керує macOS.",
                      "macOS handles these keys while System Settings is in front.",
                      "Пока «Системные настройки» впереди, клавишами управляет macOS.")
        }
        if input.gate.interrupted {
            return tr("Клавіші повернуто macOS. Після перевірки доступу їх можна ввімкнути вручну.",
                      "macOS is handling these keys again. Check access before turning them back on.",
                      "Клавишами снова управляет macOS. После проверки доступа их можно включить вручную.")
        }
        if !input.gate.trusted {
            return tr("Для заміни індикаторів і ⌘Tab потрібен Універсальний доступ. ⌥Tab працює окремо.",
                      "Replacing system indicators and ⌘Tab needs Accessibility. ⌥Tab works independently.",
                      "Для замены индикаторов и ⌘Tab нужен универсальный доступ. ⌥Tab работает отдельно.")
        }
        if input.keeps {
            return tr("Гучність, яскравість і ⌘Tab. Чекає, поки Системні параметри попереду. ⌥Tab працює окремо.",
                      "Volume, brightness and ⌘Tab. Pauses while System Settings is in front. ⌥Tab works independently.",
                      "Громкость, яркость и ⌘Tab. Ждёт, пока «Системные настройки» впереди. ⌥Tab работает отдельно.")
        }
        return tr("Гучність, яскравість і ⌘Tab. Вимкнеться після виходу з Notchly або відкриття Системних параметрів. ⌥Tab працює окремо.",
                  "Volume, brightness and ⌘Tab. Turns off when you quit Notchly or open System Settings. ⌥Tab works independently.",
                  "Громкость, яркость и ⌘Tab. Отключится при выходе из Notchly или открытии «Системных настроек». ⌥Tab работает отдельно.")
    }
    var body:some View {
        let label = tr("Системні клавіші","System keys","Системные клавиши")
        row(label,detail) {
            if input.gate.settings || !input.gate.trusted {
                Button(tr("Перевірити ще раз","Check again"),action:input.check)
            }
            Toggle(label,isOn:Binding(get:{ input.gate.open },set:input.setEnabled))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(input.gate.settings || !input.gate.trusted || input.gate.asleep)
        }
        if input.gate.open || input.keeps {
            divider
            toggle(tr("Вмикати завжди","Always on","Включать всегда"),$input.keeps,
                   tr("Після перезапуску й після Системних параметрів. Після аварійного завершення клавіші лишаться в macOS.",
                      "After a restart and after System Settings. After an unexpected quit, the keys stay with macOS.",
                      "После перезапуска и после «Системных настроек». После аварийного завершения клавиши останутся у macOS."))
        }
    }
}

struct AccessPreferences: SettingsPart {
    let hub:Hub
    @ObservedObject var tray:MenuBarIcons
    @State private var revision = 0
    var body:some View {
        group { InputSafetySettings(input:hub.inputSafety) }
        group {
            permission(tr("Універсальний доступ","Accessibility","Универсальный доступ"),tray.allowed,"Accessibility")
            divider
            permission(tr("Запис екрана","Screen Recording","Запись экрана"),CGPreflightScreenCaptureAccess(),"ScreenCapture")
            divider
            permission(tr("Мікрофон","Microphone","Микрофон"),AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,"Microphone")
            divider
            permission(tr("Камера","Camera","Камера"),AVCaptureDevice.authorizationStatus(for:.video) == .authorized,"Camera")
        }
        .id(revision)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            check()
        }
        if !tray.allowed {
            accessibilityRequest(tray,detail:tr("Дозволяє керувати вікнами, значками, клавішами гучності та яскравості.",
                                               "Use windows, menu bar icons, volume and brightness keys.","Для управления окнами, значками и клавишами громкости и яркости."))
        }
        group {
            permission(tr("Календар","Calendar"),EKEventStore.authorizationStatus(for:.event) == .fullAccess,"Calendars")
            divider
            permission(tr("Нагадування","Reminders"),EKEventStore.authorizationStatus(for:.reminder) == .fullAccess,"Reminders")
            divider
            permission(tr("Контакти","Contacts","Контакты"),CNContactStore.authorizationStatus(for:.contacts) == .authorized,"Contacts")
            divider
            permission(tr("Субтитри на пристрої","On-device captions","Субтитры на устройстве"),SFSpeechRecognizer.authorizationStatus() == .authorized,"SpeechRecognition")
        }
        group {
            row(tr("Музика й браузери","Music and browsers","Музыка и браузеры"),
                tr("Для керування Music і Spotify та визначення відео можна надати доступ у розділі «Автоматизація». Вибір профілю браузера потрібен лише для його значка.",
                   "Allow Automation for Music, Spotify or video detection. Only a browser shortcut needs its selected profile.",
                   "Доступ к Music, Spotify и распознаванию видео настраивается в «Автоматизации». Профиль браузера нужен только для его ярлыка.")) {
                Button(tr("Автоматизація…","Automation…","Автоматизация…")) { open("Automation") }
            }
        }
        Button(tr("Перевірити ще раз","Check again"),action:check)
    }
    private func check() {
        revision &+= 1
        hub.inputSafety.check()
        tray.checkAccess()
        hub.widgets.people.refresh()
        hub.widgets.calendar.refresh()
    }
    private func open(_ key:String) {
        NotificationCenter.default.post(name:InputSafety.willOpenSettings,object:nil)
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+key) {
            NSWorkspace.shared.open(url)
        }
    }
    private func permission(_ label:String,_ allowed:Bool,_ key:String) -> some View {
        row(label) {
            if allowed {
                Label(tr("Дозволено","Allowed","Разрешено"),systemImage:"checkmark.circle.fill").foregroundStyle(.green)
            }
            Button(tr("Налаштування системи…","System Settings…","Системные настройки…")) {
                open(key)
            }
        }
    }
}

struct WidgetPreferences: SettingsPart {
    let hub:Hub
    @ObservedObject var store:DockStore
    let page:SettingsPage
    private var widgets:[DockWidget] {
        switch page {
        case .dockClock: DockWidget.allCases.filter { $0.group == .time || $0.group == .timers }
        case .dockCalendar: DockWidget.allCases.filter { $0.group == .calendar || $0 == .tasks }
        case .dockDeveloper: [.github]
        case .dockTerminal: [.terminal]
        case .dockMetrics: [.cpu,.rings,.memory,.network,.battery,.disk]
        case .dockWeather: DockWidget.allCases.filter { $0.group == .weather }
        case .dockPaste: [.clipboard,.snippets,.lastCopy]
        default: []
        }
    }
    private var profile:DockProfile { store.options.active }
    var body:some View {
        HStack { WorkspacePicker(store:store); Spacer(); Button(SettingsPage.dockWidgets.title) { hub.settingsPage = .dockWidgets } }
        group {
            ForEach(widgets) { widget in
                let active = profile.items.filter { $0.widget == widget }
                if widget != widgets.first { divider }
                row(widget.label) {
                    HStack(spacing:9) {
                        if let entry = active.first {
                            Button(tr("Налаштувати","Configure")) {
                                store.editing = entry.id; hub.settingsPage = .dockSpaces
                            }
                        }
                        Toggle("",isOn:Binding(get:{ !active.isEmpty },set:{ add in
                            if add { store.add(.widget(widget)) }
                            else { store.changeProfile(profile.id) { p in p.items.removeAll { $0.widget == widget } } }
                        })).labelsHidden().accessibilityLabel(widget.label)
                    }
                }
                ForEach(active) { entry in
                    if widget.group == .time {
                        DockWidgetConfiguration(store:store,entry:entry,profile:profile.id,widget:widget)
                    } else if widget == .github || widget.group == .weather {
                        DockOnlinePanel(data:hub.widgets.online,store:store,profile:profile.id,initial:entry)
                            .padding(14).frame(maxWidth:.infinity).frame(height:390)
                            .background { DockCardFinish(theme:profile.theme,corner:11) }
                            .environment(\.dockPopupTheme,profile.theme)
                            .environment(\.colorScheme,profile.theme.bright ? .light:.dark)
                            .padding(.bottom,10)
                    }
                }
            }
            if page == .dockTerminal { DockTerminalOptions(store:store) }
            if page == .dockMetrics {
                divider
                row(tr("Оновлення показників","Refresh interval","Обновление показателей")) {
                    Picker("",selection:store.textBinding("metrics.pace","2")) {
                        ForEach([1,2,5,10],id:\.self) { n in Text("\(n) s").tag(String(n)) }
                    }.pickerStyle(.segmented).fixedSize().labelsHidden()
                }
            }
            if page == .dockPaste {
                divider
                toggle(tr("Буфер обміну за ⌃ ⌥ V","Clipboard with ⌃ ⌥ V","Буфер обмена по ⌃ ⌥ V"),store.flagBinding("paste.keys"))
                divider
                row(tr("Копіювання","Clipboard history","История копирования")) { ClipHistoryControl(board:hub.clipboard) }
                divider
                ClipHistoryRules(board:hub.clipboard).frame(height:276).padding(12)
            }
        }
    }
}
