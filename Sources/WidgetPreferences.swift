import AppKit
import SwiftUI
import AVFoundation
import Contacts
import EventKit

struct AccessPreferences: SettingsPart {
    @ObservedObject var tray:MenuBarIcons
    @State private var revision = 0
    var body:some View {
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
            revision += 1
            tray.refresh()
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
        }
    }
    private func permission(_ label:String,_ allowed:Bool,_ key:String) -> some View {
        row(label) {
            if allowed {
                Label(tr("Дозволено","Allowed","Разрешено"),systemImage:"checkmark.circle.fill").foregroundStyle(.green)
            }
            Button(tr("Налаштування системи…","System Settings…","Системные настройки…")) {
                if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+key) { NSWorkspace.shared.open(url) }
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
                            .background(Color(dock:0x292831),in:RoundedRectangle(cornerRadius:11))
                            .environment(\.colorScheme,.dark).padding(.bottom,10)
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
