import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A deliberately small allowlist. Never serialize app settings themselves,
/// process names, URLs, logs, user paths, session data or a hardware UUID.
struct SupportReport {
    struct Screen {
        let width:Int,height:Int,scale:Double,notch:Bool
    }
    var host:OperatingSystemVersion
    var version:String
    var build:String
    var preview:Bool
    var monitors:[Screen]
    var dock:Bool
    var edge:DockEdge
    var displays:DockScreens
    var theme:DockTheme
    var spaces:Int
    var saver:Bool
    var shortcuts:Int
    var switcher:Bool
    var studio:Bool
    var menu:Bool
    var volume:PanelOptions.Popups.Edge
    var brightness:PanelOptions.Popups.Edge
    var agent:PanelOptions.Popups.Edge
    var systemMotion:Bool
    var language:AppLanguage
    var limited:Bool
    var accessibility:Bool
    var screenCapture:Bool
    @MainActor static func capture(_ hub:Hub) -> SupportReport {
        let dock = hub.dock,settings = dock.options,info = hub.options.popups
        let conflicts = hub.refusedKeys.count + dock.shortcutsFailed.count + dock.utilityConflicts.count + dock.spaceConflicts.count
        let windows = WindowPreferences(settings.preferences)
        let displays = NSScreen.screens.map {
            Screen(width:Int($0.frame.width),height:Int($0.frame.height),scale:$0.backingScaleFactor,notch:$0.safeAreaInsets.top > 0)
        }
        return .init(host:ProcessInfo.processInfo.operatingSystemVersion,version:VersionBadge.version,
                     build:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "",
                     preview:DockStore.preview,monitors:displays,dock:settings.enabled,edge:settings.edge,
                     displays:settings.displays,theme:settings.active.theme,spaces:settings.profiles.count,
                     saver:dock.batterySaver,shortcuts:conflicts,switcher:windows.enabled,
                     studio:hub.studio.options.shortcutsEnabled,menu:hub.options.menuBar.icon,
                     volume:info.volumeEdge,brightness:info.brightnessEdge,agent:info.agentEdge,
                     systemMotion:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                     language:hub.language,limited:ProcessInfo.processInfo.isLowPowerModeEnabled,
                     accessibility:hub.tray.allowed,screenCapture:hub.shots.source.allowed())
    }
    func text(includeAccess:Bool) -> String {
        func digits(_ value:String) -> String {
            guard !value.isEmpty,value.utf8.count <= 24,value.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }) else { return "–" }
            return value
        }
        func status(_ on:Bool) -> String { on ? "on":"off" }
        #if arch(arm64)
        let cpu = "Apple Silicon"
        #else
        let cpu = "Intel"
        #endif
        var rows = [
            "Notchly \(digits(version)) (\(digits(build))) \(preview ? "Preview":"Release")",
            "macOS \(host.majorVersion).\(host.minorVersion).\(host.patchVersion) · \(cpu) · \(language.rawValue)",
            "Reduce Motion \(status(systemMotion)) · Low Power \(status(limited))",
            "",
            "Dock \(status(dock)) · \(edge.rawValue) · \(displays.rawValue) · \(theme.id)",
            "Workspaces \(spaces) · Energy saving \(status(saver))",
            "Menu icon \(status(menu)) · Switcher \(status(switcher))",
            "Studio shortcuts \(status(studio)) · Shortcut conflicts \(shortcuts)",
            "Volume \(volume.rawValue) · Brightness \(brightness.rawValue) · Agents \(agent.rawValue)",""
        ]
        for (i,m) in monitors.enumerated() {
            rows.append("Display \(i+1) · \(m.width) × \(m.height) @\(m.scale)× · Notch \(status(m.notch))")
        }
        if includeAccess { rows += ["","Accessibility \(status(accessibility)) · Screen Recording \(status(screenCapture))"] }
        return rows.joined(separator:"\n")
    }
    func write(to file:URL,includeAccess:Bool) throws {
        try Data(text(includeAccess:includeAccess).utf8).write(to:file,options:.atomic)
    }
}

struct SupportReportButton:SettingsPart {
    let hub:Hub
    @State private var show = false
    var body:some View {
        group {
            row(tr("Локальна діагностика","Local diagnostics","Локальная диагностика"),
                tr("Переглянь звіт і вибери, чи зберегти його. Нічого не надсилається.",
                   "Review the report before saving a copy. Nothing is sent.",
                   "Перед сохранением можно прочитать отчёт. Отправки нет.")) {
                Button(tr("Переглянути…","Preview…","Посмотреть…")) { show = true }
            }
        }
        .sheet(isPresented:$show) { SupportReportView(report:.capture(hub)) }
    }
}

struct SupportReportView:View {
    let report:SupportReport
    @Environment(\.dismiss) private var dismiss
    @State var includeAccess = false
    @State private var feedback:String?
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Label(tr("Локальна діагностика","Local diagnostics","Локальная диагностика"),systemImage:"waveform.path.ecg")
                .font(.title3.weight(.semibold))
            ScrollView {
                Text(verbatim:report.text(includeAccess:includeAccess))
                    .font(.system(size:12,design:.monospaced)).lineSpacing(4).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(14)
            }.frame(height:278).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
            Toggle(tr("Додати стан дозволів","Include permission status","Добавить состояние разрешений"),isOn:$includeAccess)
                .onChange(of:includeAccess) { _,_ in feedback = nil }
            if let feedback { Text(feedback).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(tr("Закрити","Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Скопіювати","Copy")) {
                    let text = report.text(includeAccess:includeAccess)
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(text,forType:.string) { feedback = tr("Скопійовано","Copied") }
                }
                Button(tr("Зберегти…","Save…","Сохранить…")) {
                    let save = NSSavePanel()
                    save.allowedContentTypes = [.plainText];save.nameFieldStringValue = "Notchly.txt"
                    guard save.runModal() == .OK,let file = save.url else { return }
                    do { try report.write(to:file,includeAccess:includeAccess);dismiss() }
                    catch { feedback = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:546)
    }
}
