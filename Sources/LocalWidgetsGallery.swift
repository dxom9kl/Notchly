import SwiftUI
import AppKit

struct LocalWidgetsGallery:SettingsPart {
    @ObservedObject var store:DockStore
    @ObservedObject var manager:LocalWidgets
    let query:String
    let pinned:Bool
    @State private var input = ""
    @State private var working = false
    @State private var added:String?
    private var matches:[LocalWidgetRef] {
        manager.list.filter { item in
            (query.isEmpty || (item.id+" "+item.title).localizedCaseInsensitiveContains(query)) &&
            (!pinned || store.options.active.items.contains { $0.localID == item.id })
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            if !pinned && query.isEmpty {
                group {
                    row(tr("Віджет із папки","Widget folder","Виджет из папки"),
                        tr("Вибери папку з widget.json. Для запуску коду запитаємо окремий дозвіл.",
                           "Choose a folder with widget.json. You'll be asked before any code runs.",
                           "Выбери папку с widget.json. На запуск кода спросим отдельное разрешение.")) {
                        if working { ProgressView().controlSize(.small) }
                        Button { pick(nil) } label: {
                            Label(tr("Вибрати…","Choose…","Выбрать…"),systemImage:"folder.badge.plus")
                        }.disabled(working)
                    }
                }
                HStack(spacing:11) {
                    sample("countdown",tr("До події","Countdown","До события"),
                           tr("Дати з файлу","Dates from a file","Даты из файла"))
                    sample("github-actions","GitHub Actions",
                           tr("Запуски через gh","Workflows via gh","Запуски через gh"))
                }
                .disabled(working)
                group {
                    toggle(tr("Приймати оновлення через CLI","Receive CLI updates","Принимать обновления через CLI"),
                           Binding(get:{ manager.accepting },set:manager.setAccepting),
                           tr("Локальні програми можуть надсилати текст або JSON. Рядки відображаються як дані.",
                              "Local apps can send text or JSON. Messages are displayed as data.",
                              "Программы на этом Mac смогут передавать текст и JSON. Строки выводятся как данные."))
                    if manager.accepting {
                        divider
                        row(tr("Новий канал","New channel","Новый канал")) {
                            TextField("build-status",text:$input).textFieldStyle(.roundedBorder).frame(width:160)
                            Button(tr("Додати","Add")) {
                                do { try manager.registerInbox(input); added = input; input = "";manager.issue = nil }
                                catch { manager.issue = error as? RecipeIssue ?? .invalid }
                            }.disabled(!WidgetRecipe.validID(input))
                        }
                    }
                }
            }
            if let issue = manager.issue,!pinned {
                Label(issue.title,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
            if !matches.isEmpty {
                heading(tr("Мої віджети","My widgets","Мои виджеты"))
                ForEach(matches) { ref in
                    LocalWidgetRow(store:store,manager:manager,ref:ref,highlight:added == ref.id)
                }
            } else if !query.isEmpty && !pinned { ContentUnavailableView.search(text:query) }
        }
    }

    private func sample(_ id:String,_ title:String,_ hint:String) -> some View {
        Button { pick(id) } label: {
            HStack(spacing:11) {
                Group {
                    if id == "countdown" {
                        VStack(spacing:0) {
                            Text("12").font(.system(size:21,weight:.bold,design:.rounded))
                            Text(tr("ДНІВ","DAYS","ДНЕЙ")).font(.system(size:8,weight:.bold)).opacity(0.7)
                        }.frame(width:56,height:49)
                            .background(LinearGradient(colors:[Color(dock:0x5ca5fc),Color(dock:0x4258f1)],startPoint:.topLeading,endPoint:.bottomTrailing),in:.rect(cornerRadius:13))
                    } else {
                        VStack(spacing:5) {
                            Image(systemName:"hammer.fill").font(.system(size:17,weight:.medium))
                            HStack(spacing:2) {
                                ForEach(0..<5,id:\.self) { i in
                                    Capsule().fill(i == 4 ? .orange:i == 2 ? .pink:Color.mint).frame(width:6,height:4)
                                }
                            }
                        }.frame(width:56,height:49)
                            .background(LinearGradient(colors:[Color(dock:0x42465b),Color(dock:0x14161c)],startPoint:.topLeading,endPoint:.bottomTrailing),in:.rect(cornerRadius:13))
                    }
                }.foregroundStyle(.white)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(size:13,weight:.semibold))
                    Text(hint).font(.system(size:11.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength:1)
                Image(systemName:"square.and.arrow.down").font(.system(size:14,weight:.medium)).foregroundStyle(.secondary)
            }.padding(12).background(SettingsPaint.group,in:.rect(cornerRadius:13))
                .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(SettingsPaint.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(tr("Зберегти копію та додати","Save a copy and add","Сохранить копию и добавить"))
    }
    private func pick(_ example:String?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = example != nil
        panel.allowsMultipleSelection = false
        panel.message = example.map { tr("Куди зберегти папку «\($0)»?","Where should the “\($0)” folder go?","Где сохранить папку «\($0)»?") }
            ?? tr("Вибери папку з widget.json","Choose a folder containing widget.json","Выбери папку с widget.json")
        panel.begin { response in
            guard response == .OK,let folder = panel.url else { return }
            manager.issue = nil
            working = true
            Task { @MainActor in
                defer { working = false }
                do {
                    var url = folder
                    if let example {
                        guard manager.find(example) == nil else { throw RecipeIssue.duplicate }
                        guard let root = Bundle.main.resourceURL?.appendingPathComponent("Widgets/"+example) else { throw RecipeIssue.folder }
                        let files = try await LocalWidgets.inspect(root)
                        url = folder.appendingPathComponent(example,isDirectory:true)
                        guard !FileManager.default.fileExists(atPath:url.path) else { throw RecipeIssue.duplicate }
                        let target = url
                        try await Task.detached(priority:.utility) { try files.unpack(at:target) }.value
                    }
                    added = try await manager.register(url)
                } catch { manager.issue = error as? RecipeIssue ?? .folder }
            }
        }
    }
}

private struct LocalWidgetRow:View {
    @ObservedObject var store:DockStore
    @ObservedObject var manager:LocalWidgets
    let ref:LocalWidgetRef
    let highlight:Bool
    @State private var consent = false
    @State private var pending:String?
    @State private var editing = false
    @State private var removing = false
    @State private var copied = false
    private var reading:WidgetReading? { manager.readings[ref.id] }
    private var attached:Bool { store.options.active.items.contains { $0.localID == ref.id } }
    private var active:Bool { !ref.recipe.needsConsent || ref.approval != nil }
    private var cli:String {
        let path = (Bundle.main.executableURL?.path ?? "Notchly").replacingOccurrences(of:"'",with:"'\\''")
        return "'\(path)' --widget push \(ref.id) 'Ready'"
    }
    private var detail:String {
        let type = ref.receives ? "CLI":ref.recipe.command != nil ? "Script":"HTML"
        let stamp = reading?.changed.map { "   ·   "+$0.formatted(date:.abbreviated,time:.standard) } ?? ""
        return type+"   ·   "+ref.id+stamp
    }
    private var permission:String {
        var parts = [String]()
        if let path = ref.path { parts.append(path) }
        if let name = ref.recipe.executable {
            parts.append(tr("Команда «\(name)» працює з твоїми правами, може читати й змінювати файли та виходити в мережу.",
                            "“\(name)” runs as your user. It can read and change files and access the network.",
                            "Команда «\(name)» запускается от твоего имени. Она может читать и менять файлы и выходить в сеть."))
        }
        if ref.recipe.web {
            let domains = (ref.recipe.network ?? []).joined(separator:", ")
            parts.append(domains.isEmpty ?
                         tr("Сторінка виконує JavaScript без доступу до мережі.","The page runs JavaScript offline.","Страница запускает JavaScript без сети.") :
                         tr("Сторінка запускає JavaScript і може звертатися до \(domains).","The page runs JavaScript and may contact \(domains).","Страница запускает JavaScript и может обращаться к \(domains)."))
        }
        parts.append(tr("Після зміни файлів знадобиться новий дозвіл.","Changes to the files require a new approval.","После изменения файлов потребуется новое разрешение."))
        return parts.joined(separator:"\n\n")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                Image(systemName:ref.icon).font(.system(size:18)).frame(width:42,height:42)
                    .background(.primary.opacity(0.06),in:.rect(cornerRadius:11))
                VStack(alignment:.leading,spacing:4) {
                    Text(ref.title).font(.system(size:13.5,weight:.semibold)).lineLimit(1)
                    Text(detail).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:2)
                if reading?.busy == true { ProgressView().controlSize(.small) }
                controls
            }
            if ref.receives {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cli,forType:.string)
                    copied = true
                } label:{
                    HStack {
                        Text("Notchly --widget push \(ref.id) 'Ready'").font(.system(size:11,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Image(systemName:copied ? "checkmark":"doc.on.doc")
                    }.foregroundStyle(.secondary).padding(9).background(.primary.opacity(0.045),in:.rect(cornerRadius:7))
                }.buttonStyle(.plain).help(tr("Скопіювати команду","Copy command","Скопировать команду"))
            }
            if let error = reading?.issue {
                Label(error.title,systemImage:"info.circle").font(.system(size:12))
                    .foregroundStyle(error == .notAllowed ? Color.secondary:.orange)
            }
        }
        .padding(12).background(SettingsPaint.group,in:.rect(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(highlight ? SettingsPaint.accent.opacity(0.6):SettingsPaint.line))
        .onAppear { if reading == nil && !active { manager.refresh(ref.id) } }
        .onChange(of:ref) { _,_ in sync() }
        .alert(tr("Дозволити «\(ref.title)»?","Allow “\(ref.title)”?","Разрешить «\(ref.title)»?"),isPresented:$consent) {
            Button(tr("Скасувати","Cancel"),role:.cancel) {}
            Button(tr("Дозволити й запустити","Allow and run","Разрешить и запустить")) {
                if let pending { manager.approve(ref.id,digest:pending) }
            }
        } message:{ Text(permission) }
        .alert(tr("Прибрати з усіх просторів?","Remove from all workspaces?","Убрать из всех пространств?"),isPresented:$removing) {
            Button(tr("Скасувати","Cancel"),role:.cancel) {}
            Button(tr("Прибрати","Remove"),role:.destructive) {
                manager.unregister(ref.id)
                for p in store.options.profiles { store.changeProfile(p.id) { $0.items.removeAll { $0.localID == ref.id } } }
            }
        } message:{ Text(tr("Файли залишаться на диску.","Your files stay on disk.","Файлы останутся на диске.")) }
        .popover(isPresented:$editing) { LocalWidgetEdit(ref:ref,manager:manager) }
    }

    @ViewBuilder private var controls:some View {
        if !active && reading?.digest != nil {
            Button(tr("Дозволити…","Allow…","Разрешить…")) { pending = reading?.digest; consent = true }.buttonStyle(.borderedProminent)
        }
        Button {
            if attached { store.changeProfile(nil) { $0.items.removeAll { $0.localID == ref.id } } }
            else { store.add(ref.entry) }
        } label:{
            Label(attached ? tr("У Dock","In Dock","В Dock"):tr("Додати","Add"),systemImage:attached ? "checkmark":"plus")
        }.disabled(!active && !attached)
        Menu {
            Button(tr("Оновити","Refresh")) { manager.refresh(ref.id) }
            Button(tr("Налаштувати…","Configure…","Настроить…")) { editing = true }
            if let path = ref.path {
                Button(tr("Відкрити у Finder","Show in Finder","Открыть в Finder")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath:path,isDirectory:true))
                }
            }
            if ref.approval != nil {
                Button(tr("Відкликати дозвіл","Revoke access","Отозвать разрешение")) { manager.revoke(ref.id) }
            }
            Divider()
            Button(tr("Прибрати…","Remove…","Убрать…"),role:.destructive) { removing = true }
        } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
    }
    private func sync() {
        for p in store.options.profiles where p.items.contains(where:{ $0.localID == ref.id }) {
            store.changeProfile(p.id) { profile in
                for i in profile.items.indices where profile.items[i].localID == ref.id {
                    profile.items[i].options.merge(ref.entry.options) { _,new in new }
                }
            }
        }
    }
}

private struct LocalWidgetEdit:View {
    let ref:LocalWidgetRef
    let manager:LocalWidgets
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var interval = 0
    @State private var width = 1.0
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            TextField(ref.recipe.name,text:$name)
            HStack {
                Text(tr("Ширина","Width"))
                Slider(value:$width.steps(of:0.25),in:1...4)
                Text(String(format:"%.2f×",width)).monospacedDigit()
            }
            if !ref.receives {
                HStack {
                    Text(tr("Інтервал у секундах","Interval in seconds","Интервал в секундах"))
                    TextField("",value:$interval,format:.number).frame(width:84)
                }
            }
            HStack {
                Spacer()
                Button(tr("Готово","Done")) {
                    manager.customize(ref.id,name:name,seconds:interval,width:width)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width:318)
            .onAppear { name = ref.name ?? "";interval = ref.period;width = ref.units }
    }
}
