import SwiftUI
import Carbon.HIToolbox

struct DockQuick: View {
    @ObservedObject var store:DockStore
    @ObservedObject var commands:DockShortcuts
    @State private var confirming = false
    @State private var switching = false
    @State private var failed = false
    private var focus:QuickCommand {
        .init(name:store.options.preferences["quick.focus.name"] ?? "",
              key:store.options.preferences["quick.focus.id"].flatMap(UUID.init(uuidString:)))
    }
    private var lockAllowed: Bool { CGPreflightPostEventAccess() && !IsSecureEventInputEnabled() }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:9) {
                DockAction(title:tr("Змінити тему","Switch appearance","Сменить тему"),symbol:"circle.lefthalf.filled") { appearance() }
                    .disabled(switching)
                DockAction(title:tr("Замкнути","Lock screen","Заблокировать"),symbol:"lock.fill") { confirming = true }
            }
            if failed {
                Button(tr("Відкрити «Вигляд»…","Open Appearance…","Открыть «Оформление»…")) {
                    if let url = URL(string:"x-apple.systempreferences:com.apple.Appearance-Settings.extension") { NSWorkspace.shared.open(url) }
                }.buttonStyle(.link)
            }
            if confirming {
                HStack {
                    Text(tr("Замкнути Mac?","Lock this Mac?","Заблокировать Mac?")).font(.callout)
                    Spacer()
                    Button(tr("Скасувати","Cancel","Отмена")) { confirming = false }
                    if lockAllowed {
                        Button(tr("Замкнути","Lock","Заблокировать")) { confirming = false;lock() }
                    } else { Text("⌃⌘Q").font(.headline.monospaced()) }
                }
            }
            HStack {
                Image(systemName:"moon.fill").foregroundStyle(.secondary)
                Text(focus.valid ? focus.name:tr("Команда фокусу","Focus shortcut","Команда фокусирования"))
                    .font(.callout).lineLimit(1)
                Spacer()
                CommandChoice(commands:commands) { item in
                    var prefs = store.options.preferences
                    prefs["quick.focus.name"] = item.name
                    prefs["quick.focus.id"] = item.key?.uuidString
                    store.options.preferences = prefs
                }
                if focus.valid {
                    Button { commands.run(focus) } label: { Image(systemName:"play.fill") }
                        .disabled(commands.busy).help(tr("Запустити","Run","Запустить"))
                    Button {
                        store.options.preferences.removeValue(forKey:"quick.focus.name")
                        store.options.preferences.removeValue(forKey:"quick.focus.id")
                    } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }
            }
            CommandProgress(commands:commands,current:focus)
        }
    }

    /// Only after a second explicit click. Respect macOS event permissions. If
    /// unavailable, show the native shortcut and leave the choice to the user.
    private func lock() {
        guard lockAllowed,let source = CGEventSource(stateID:.hidSystemState),
              let press = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_Q),keyDown:true),
              let release = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_Q),keyDown:false) else { return }
        for e in [press,release] { e.flags = [.maskControl,.maskCommand];e.post(tap:.cghidEventTap) }
    }
    private func appearance() {
        guard !switching else { return }
        switching = true
        Task { @MainActor in
            let success = await Task.detached(priority:.userInitiated) {
                let tool = Process()
                tool.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
                tool.arguments = ["-e",#"tell application "System Events" to tell appearance preferences to set dark mode to not (get dark mode)"#]
                tool.standardInput = FileHandle.nullDevice
                tool.standardOutput = FileHandle.nullDevice
                tool.standardError = FileHandle.nullDevice
                do { try tool.run() } catch { return false }
                tool.waitUntilExit()
                return tool.terminationStatus == 0
            }.value
            failed = !success; switching = false
        }
    }
}
