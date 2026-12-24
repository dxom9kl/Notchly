import SwiftUI
import AppKit

/// Loading the shortcut catalogue is an explicit action. Keep a single in-flight
/// command across panels and never retry one that might have side effects.
@MainActor
final class DockShortcuts: ObservableObject {
    enum Status:Equatable { case idle, listing, running, done, failed }
    @Published private(set) var status = Status.idle
    @Published private(set) var choices:[QuickCommand] = []
    @Published private(set) var selected:QuickCommand?
    var busy:Bool { status == .running || status == .listing }
    typealias Execute = @Sendable ([String]) throws -> String
    private let invoke: Execute
    init(invoke:@escaping Execute = { try DockShortcuts.command($0) }) { self.invoke = invoke }

    func list() {
        guard !busy else { return }
        status = .listing;selected = nil
        Task { [weak self,invoke] in
            let results = await Task.detached(priority:.userInitiated) {
                (try? invoke(["list","--show-identifiers"])).map(QuickCommand.read)
            }.value
            self?.choices = results ?? []
            self?.status = results != nil ? .idle:.failed
        }
    }
    func run(_ item: QuickCommand) {
        guard let args = item.runArguments,!busy else { return }
        status = .running;selected = item
        Task { [weak self,invoke] in
            let success = await Task.detached(priority:.userInitiated) { (try? invoke(args)) != nil }.value
            self?.status = success ? .done:.failed
        }
    }
    nonisolated static func command(_ args:[String]) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/shortcuts")
        task.arguments = args
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        let output = Pipe(), listing = args.first == "list"
        if listing { task.standardOutput = output } else { task.standardOutput = FileHandle.nullDevice }
        try task.run()
        var data = Data()
        if listing {
            while let block = try output.fileHandleForReading.read(upToCount:32_768),!block.isEmpty {
                if data.count + block.count > 2_097_152 {
                    if task.isRunning { task.terminate() }
                    throw CocoaError(.fileReadTooLarge)
                }
                data.append(block)
            }
        }
        task.waitUntilExit()
        guard task.terminationReason == .exit,task.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        return String(decoding:data,as:UTF8.self)
    }
}

struct CommandChoice:View {
    @ObservedObject var commands:DockShortcuts
    let choose:(QuickCommand)->Void
    var body:some View {
        if commands.choices.isEmpty {
            Button(action:commands.list) {
                Label(tr("Вибрати…","Choose…","Выбрать…"),systemImage:"list.bullet")
            }.disabled(commands.busy)
        } else {
            Menu {
                ForEach(commands.choices) { item in Button(item.name) { choose(item) } }
                Divider()
                Button(tr("Оновити","Refresh","Обновить"),action:commands.list)
            } label: { Image(systemName:"list.bullet") }
                .fixedSize().disabled(commands.busy).help(tr("Вибрати…","Choose…","Выбрать…"))
        }
    }
}

struct CommandProgress:View {
    @ObservedObject var commands:DockShortcuts
    let current: QuickCommand
    var body:some View {
        Group {
            if commands.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(commands.selected?.name ?? tr("Команди","Shortcuts","Команды")).lineLimit(1)
                }
            } else if commands.selected == current || commands.selected == nil {
                if commands.status == .failed {
                    Label(tr("Перевір назву та дозвіл у Командах.","Check the name and access in Shortcuts.","Проверь название и доступ в «Командах»."),systemImage:"exclamationmark.circle")
                        .foregroundStyle(.orange)
                } else if commands.status == .done {
                    Label(tr("Виконано","Completed","Выполнено"),systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                }
            }
        }.font(.caption)
    }
}

struct WidgetShortcutPanel: View {
    @ObservedObject var store:DockStore
    @ObservedObject var commands:DockShortcuts
    let entry:DockEntry
    let profile:UUID
    @State private var name = ""
    @State private var stored:QuickCommand?
    @State private var mark = "square.stack.3d.up.fill"
    @State private var saved = false
    static let symbols = ["square.stack.3d.up.fill","bolt.fill","moon.fill","paperplane.fill","wand.and.stars","terminal.fill","house.fill","timer"]
    private var command:QuickCommand {
        let text = name.trimmingCharacters(in:.whitespacesAndNewlines)
        return QuickCommand(name:text,key:stored?.name == text ? stored?.key:nil)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                TextField(tr("Назва команди","Shortcut name","Название команды"),text:$name).textFieldStyle(.roundedBorder)
                CommandChoice(commands:commands) { selected in name = selected.name; stored = selected }
            }
            HStack(spacing:7) {
                ForEach(Self.symbols,id:\.self) { symbol in
                    Button { mark = symbol } label: {
                        Image(systemName:symbol).frame(width:33,height:32)
                            .background(.white.opacity(mark == symbol ? 0.21:0.04),in:RoundedRectangle(cornerRadius:9))
                    }.buttonStyle(.plain).accessibilityLabel(symbol)
                }
            }
            HStack {
                Button(saved ? tr("Збережено","Saved","Сохранено"):tr("Зберегти","Save","Сохранить")) { save() }
                    .disabled(!command.valid || saved)
                Button(tr("Запустити","Run","Запустить")) { save();commands.run(command) }
                    .disabled(!command.valid || commands.busy)
                Spacer()
                Button(tr("Команди…","Shortcuts…","Команды…")) { NSWorkspace.shared.open(URL(string:"shortcuts://")!) }
                    .buttonStyle(.link)
            }
            CommandProgress(commands:commands,current:command)
            Spacer(minLength:0)
        }.onAppear {
            name = entry.options["name"] ?? ""
            stored = .init(name:name,key:entry.options["shortcutID"].flatMap(UUID.init(uuidString:)))
            mark = entry.options["symbol"] ?? Self.symbols[0]
        }.onChange(of:name) { _,_ in saved = false }.onChange(of:mark) { _,_ in saved = false }
    }
    private func save() {
        guard command.valid else { return }
        store.edit(entry.id,profile:profile) {
            $0.options["name"] = command.name
            $0.options["shortcutID"] = command.key?.uuidString
            $0.options["symbol"] = mark
            $0.alias = command.name
        }
        saved = true
    }
}
