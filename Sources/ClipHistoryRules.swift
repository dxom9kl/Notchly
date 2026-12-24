import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ClipHistoryControl:View {
    @ObservedObject var board:Clipboard
    var compact = false

    var body:some View {
        HStack(spacing:6) {
            if board.recording {
                Button { board.pause(!board.paused) } label:{
                    Image(systemName:board.paused ? "play.fill":"pause.fill")
                        .foregroundStyle(board.paused ? Color.orange:Color.secondary)
                }.buttonStyle(.plain)
                    .help(board.paused ? tr("Продовжити","Resume","Продолжить"):
                          tr("Зупинити збір, залишити картки","Pause and keep cards","Приостановить и оставить карточки"))
                    .accessibilityLabel(board.paused ? tr("Продовжити","Resume","Продолжить"):tr("Пауза","Pause"))
            }
            let label = board.paused ? tr("Пауза","Paused","Пауза"):tr("Історія","History")
            Toggle(label,isOn:Binding(get:{ board.recording },set:board.setRecording))
                .toggleStyle(.switch).controlSize(compact ? .mini:.small).fixedSize()
                .help(tr("Вимкнення очищає незакріплену історію.","Turning off removes unpinned history.",
                         "При выключении незакреплённая история удаляется."))
        }
    }
}

struct ClipHistoryRules:View {
    @ObservedObject var board:Clipboard
    @State private var title = ""
    @State private var editing:UUID?
    @State private var confirmErase = false
    @State private var invalid = false

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                HStack(spacing:16) {
                    Toggle(tr("Файли та папки","Files & folders"),isOn:$board.policy.files)
                    Toggle(tr("Зображення","Images"),isOn:$board.policy.images)
                    Toggle(tr("Закривати після копіювання","Close after copy"),isOn:$board.policy.closeAfterCopy)
                }
                Toggle(tr("Приховати вміст на віджетах","Show type only on widgets","На виджетах показывать только тип"),isOn:$board.privatePreview)
                HStack(spacing:15) {
                    Picker(tr("Зберігати","Keep"),selection:$board.policy.retention) {
                        Text(tr("До виходу","Until quit")).tag(0)
                        Text("10 min").tag(600)
                        Text("1 h").tag(3600)
                        Text("24 h").tag(86400)
                    }.fixedSize()
                    Stepper("\(board.policy.limit) "+tr("карток","items"),value:$board.policy.limit,in:10...500,step:10)
                    Spacer(minLength:4)
                    Button(tr("Очистити незакріплені","Clear unpinned")) { board.clear() }
                        .disabled(!board.clips.contains(where:{ !$0.pinned }))
                }
                Divider()
                categories
                Divider()
                exclusions
                Text(tr("Закріплений текст і посилання на файли зберігаються локально. Інша історія зникає після виходу.",
                        "Pinned text and file references stay on this Mac. Other history clears on quit.")).font(.caption).foregroundStyle(.secondary)
                if confirmErase {
                    HStack {
                        Text(tr("Видалити історію, закріплене й категорії?","Erase history, pins and categories?",
                                "Удалить историю, закреплённое и категории?"))
                        Spacer()
                        Button(tr("Скасувати","Cancel")) { confirmErase = false }
                        Button(tr("Видалити все","Erase all","Удалить всё"),role:.destructive) {
                            board.eraseAll()
                            reset()
                            confirmErase = false
                        }.foregroundStyle(.red)
                    }
                } else {
                    Button(tr("Очистити все…","Erase everything…","Очистить всё…")) { confirmErase = true }
                        .foregroundStyle(.red).disabled(board.clips.isEmpty && board.groups.isEmpty)
                }
            }.padding([.trailing,.bottom],6).controlSize(.small)
        }
    }
    private var categories:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Image(systemName:"tag")
                TextField(tr("Назва категорії","Category name","Название категории"),text:$title)
                    .textFieldStyle(.roundedBorder).onSubmit(save)
                if editing != nil { Button(tr("Скасувати","Cancel"),action:reset) }
                Button(editing == nil ? tr("Додати","Add"):tr("Зберегти","Save"),action:save)
                    .disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (editing == nil && board.groups.count >= 30))
            }
            if invalid { Text(tr("Ця назва вже зайнята","This name is taken","Название уже занято")).foregroundStyle(.orange).font(.caption) }
            ForEach(board.groups) { entry in
                HStack {
                    Text(entry.title).fontWeight(.medium).lineLimit(1)
                    Spacer()
                    Button { title = entry.title;editing = entry.id;invalid = false } label:{ Image(systemName:"pencil") }
                        .help(tr("Перейменувати","Rename","Переименовать"))
                    Button { board.deleteGroup(entry.id);if editing == entry.id { reset() } } label:{ Image(systemName:"minus.circle") }
                        .help(tr("Прибрати категорію, залишити картки","Remove category, keep cards",
                                 "Удалить категорию, сохранить карточки"))
                }.buttonStyle(.plain)
            }
        }
    }
    private var exclusions:some View {
        VStack(alignment:.leading,spacing:7) {
            Button(tr("Не записувати копії з програми…","Exclude an app…")) {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.application]
                panel.directoryURL = URL(fileURLWithPath:"/Applications")
                panel.allowsMultipleSelection = true
                if panel.runModal() == .OK { board.policy.exclusions.formUnion(panel.urls.map(\.path)) }
            }
            ForEach(board.policy.exclusions.sorted(),id:\.self) { path in
                HStack {
                    Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1);Spacer()
                    Button { board.policy.exclusions.remove(path) } label:{ Image(systemName:"minus.circle") }
                        .help(tr("Забрати","Remove"))
                }
            }
        }
    }
    private func reset() { title = "";editing = nil;invalid = false }
    private func save() {
        guard board.group(title,renaming:editing) != nil else { invalid = true;return }
        reset()
    }
}
