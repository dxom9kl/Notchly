import SwiftUI
import AppKit
import Carbon.HIToolbox

extension Clip.Kind {
    var glyph: String {
        switch self {
        case .text: "text.alignleft"
        case .picture: "photo"
        case .link: "link"
        case .color: "eyedropper"
        case .file: "doc.fill"
        case .folder: "folder.fill"
        }
    }
    var label: String {
        switch self {
        case .text: tr("Текст","Text")
        case .picture: tr("Зображення","Images")
        case .link: tr("Посилання","Links")
        case .color: tr("Кольори","Colors")
        case .file: tr("Файли","Files")
        case .folder: tr("Папки","Folders")
        }
    }
}

struct DockClipboardFace: View {
    @ObservedObject var board:Clipboard
    @ObservedObject var day:WidgetDay
    let widget:DockWidget
    let unit:CGFloat
    var body:some View {
        if widget == .lastCopy,let item = board.latest {
            if board.privatePreview {
                Image(systemName:item.kind.glyph).font(.system(size:unit*0.48)).accessibilityLabel(item.kind.label)
            } else if item.picture != nil { ClipPicture(clip:item).frame(width:unit,height:unit*0.87).clipShape(RoundedRectangle(cornerRadius:10)) }
            else {
                HStack(spacing:5) {
                    Image(systemName:item.kind.glyph).font(.system(size:unit*0.36))
                    Text(item.text).font(.system(size:unit*0.22,weight:.medium)).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
        } else {
            let count = widget == .snippets ? day.state.snippets.count+board.clips.filter({ $0.pinned && $0.files.isEmpty }).count:board.clips.count
            Image(systemName:widget.symbol).font(.system(size:unit*0.53))
                .overlay(alignment:.bottomTrailing) {
                    if count > 0 {
                        Text("\(count)").font(.system(size:unit*0.21,weight:.bold)).foregroundStyle(.white)
                            .padding(3).background(.indigo,in:Capsule()).offset(x:unit*0.14,y:1)
                    }
                }
        }
    }
}

struct DockClipboardPanel:View {
    @ObservedObject var board:Clipboard
    let close:()->Void
    @State private var query = ""
    @State private var kind:Clip.Kind?
    @State private var favorites = false
    @State private var group:UUID?
    @State private var rules = false
    @State private var copied:UUID?
    @State private var target:NSRunningApplication?
    @FocusState private var focus:Bool
    @AppStorage("dock.clipSize") private var width = 164.0
    private var matching:[Clip] { board.search(query,kind:kind,group:group,pinned:favorites) }
    private var activeGroup:Clipboard.Group? { board.groups.first { $0.id == group } }

    var body:some View {
        let displayed = matching
        VStack(spacing:10) {
            HStack(spacing:9) {
                Button { rules.toggle();focus = !rules } label:{ Image(systemName:rules ? "chevron.left":"gearshape") }
                    .help(tr("Правила історії","History settings"))
                if !rules {
                    TextField(tr("Пошук у буфері","Search clipboard"),text:$query).textFieldStyle(.roundedBorder)
                        .focused($focus).onSubmit { if let first = matching.first { copy(first) } }
                        .accessibilityLabel(tr("Пошук у буфері","Search clipboard"))
                    Picker("",selection:$kind) {
                        Text(tr("Усі типи","All types")).tag(Clip.Kind?.none)
                        ForEach(Clip.Kind.allCases,id:\.self) { k in Label(k.label,systemImage:k.glyph).tag(Optional(k)) }
                    }.frame(maxWidth:132).labelsHidden()
                    Toggle(isOn:$favorites) { Image(systemName:"pin.fill") }.toggleStyle(.button)
                        .help(tr("Закріплені","Pinned","Закреплённые"))
                    Slider(value:$width,in:128...270).frame(width:64)
                        .accessibilityLabel(tr("Розмір карток","Card size","Размер карточек"))
                }
                Spacer(minLength:0)
                ClipHistoryControl(board:board)
            }
            if rules {
                ClipHistoryRules(board:board)
            } else {
                if !board.groups.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing:6) {
                            filter(tr("Усі","All","Все"),id:nil)
                            ForEach(board.groups) { filter($0.title,id:$0.id) }
                        }
                    }.scrollIndicators(.never)
                }
                if displayed.isEmpty {
                    ContentUnavailableView(board.denied ? tr("Немає доступу","Clipboard access denied"):tr("Тут порожньо","No items"),
                        systemImage:"clipboard",description:Text(board.recording ? tr("Скопіюй щось або зміни фільтри.","Copy something or change filters."):
                            tr("Увімкни історію для нових копій.","Enable history to keep new copies.")))
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing:10) { ForEach(displayed) { item in card(item) } }
                            .padding(.bottom,6)
                    }.scrollIndicators(.automatic)
                }
            }
        }
        .onAppear {
            focus = true
            if AXIsProcessTrusted(),!IsSecureEventInputEnabled(),let app = NSWorkspace.shared.frontmostApplication,
               app.processIdentifier != getpid(),app.activationPolicy == .regular { target = app }
        }
        .onChange(of:board.groups) { if activeGroup == nil { group = nil } }
        .task(id:copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for:.seconds(1.25))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func filter(_ title:String,id:UUID?) -> some View {
        Button { group = id } label:{
            Text(title).font(.system(size:11,weight:.medium)).lineLimit(1).padding(.horizontal,10).padding(.vertical,4)
                .foregroundStyle(group == id ? .black:.white)
                .background(group == id ? Color.white:Color.white.opacity(0.09),in:Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(group == id ? .isSelected:[])
    }
    private func copy(_ clip:Clip) {
        guard board.copy(clip) else { return }
        copied = clip.id
        if board.policy.closeAfterCopy { close() }
    }
    // A separate, labelled action pastes only into the app that stayed
    // in front. A normal click or Return only writes the clipboard.
    private func paste(_ item:Clip,into app:NSRunningApplication) {
        guard board.copy(item) else { return }
        let generation = board.copyGeneration
        let pid = app.processIdentifier
        close()
        Task { @MainActor [board] in
            try? await Task.sleep(for:.milliseconds(160))
            guard !app.isTerminated,app.isActive,let active = NSWorkspace.shared.frontmostApplication,
                  active == app,Clipboard.mayPaste(chosen:pid,current:active.processIdentifier,secure:IsSecureEventInputEnabled(),
                          trusted:AXIsProcessTrusted(),changed:!board.stillOwnsCopy(generation)),
                  let down = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
                  let up = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false) else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(pid)
            up.postToPid(pid)
        }
    }
    private func card(_ item:Clip) -> some View {
        let tint = accent(item.kind)
        let group = board.groups.first { $0.id == item.category }
        let issue = board.missing == item.id
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:7) {
                if let app = item.app { ClipSourceIcon(path:app) }
                Image(systemName:item.kind.glyph).foregroundStyle(tint)
                Spacer(minLength:2)
                if item.canPin {
                    Button { board.togglePin(item) } label: {
                        Image(systemName:item.pinned ? "pin.fill":"pin").foregroundStyle(item.pinned ? Color.yellow:Color.secondary)
                    }.help(item.pinned ? tr("Відкріпити","Unpin"):tr("Закріпити","Pin","Закрепить"))
                }
                Menu {
                    Button(tr("Копіювати","Copy")) { copy(item) }
                    if let target,let name = target.localizedName {
                        Button(tr("Вставити в ","Paste into ","Вставить в ")+name) { paste(item,into:target) }
                    }
                    if !item.files.isEmpty {
                        Button(tr("Копіювати назви","Copy names","Скопировать названия")) { board.put(text:item.text);close() }
                    }
                    if item.canPin,!board.groups.isEmpty {
                        Menu(tr("Закріпити в категорії","Pin in category","Закрепить в категории")) {
                            ForEach(board.groups) { collection in
                                Button { board.assign(item,to:collection.id) } label:{
                                    if item.category == collection.id { Label(collection.title,systemImage:"checkmark") }
                                    else { Text(collection.title) }
                                }
                            }
                            if item.category != nil {
                                Divider()
                                Button(tr("Без категорії","No category","Без категории")) { board.assign(item,to:nil) }
                            }
                        }
                    }
                    Divider()
                    Button(tr("Забрати","Remove"),role:.destructive) { board.remove(item) }
                } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }.buttonStyle(.plain).font(.system(size:12))
            Button { copy(item) } label: {
                ZStack(alignment:.topLeading) {
                    if item.picture != nil {
                        ClipPicture(clip:item).frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                    } else if let value = Clip.hex(item.text) {
                        RoundedRectangle(cornerRadius:9).fill(Color(dock:value)).overlay {
                            Text(item.text).font(.callout.monospaced()).foregroundStyle(.white).padding(5).background(.black.opacity(0.54),in:Capsule())
                        }
                    } else {
                        Text(item.text.prefix(350)).font(.system(size:13,weight:.medium)).lineLimit(6).multilineTextAlignment(.leading)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).clipShape(RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(tr("Копіювати","Copy"))
            HStack(spacing:4) {
                if issue {
                    Label(tr("Недоступно","Unavailable","Недоступно"),systemImage:"exclamationmark.circle")
                        .foregroundStyle(.orange).lineLimit(1)
                } else if let group {
                    Text(group.title).lineLimit(1).foregroundStyle(tint)
                } else {
                    Text(item.date,style:.time)
                }
                Spacer(minLength:1)
                if copied == item.id { Image(systemName:"checkmark").foregroundStyle(.mint) }
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(11).frame(width:min(270,max(128,width)),height:board.groups.isEmpty ? 178:163)
         .background(LinearGradient(colors:[tint.opacity(0.15),.white.opacity(0.055)],startPoint:.topLeading,endPoint:.bottomTrailing),
                     in:RoundedRectangle(cornerRadius:15))
         .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(tint.opacity(0.18)))
    }
    private func accent(_ type:Clip.Kind) -> Color {
        switch type {
        case .text:Color(dock:0xb7bafc)
        case .link:Color(dock:0x6dcaff)
        case .file,.folder:Color(dock:0xffc979)
        case .picture:Color(dock:0x6cdbba)
        case .color:Color(dock:0xf9a8d4)
        }
    }
}

private struct ClipSourceIcon:View {
    let path:String
    @State private var image:NSImage?
    var body:some View {
        Group { if let image { Image(nsImage:image).resizable().scaledToFit().frame(width:18,height:18) } }
            .task(id:path) { image = await Task.detached(priority:.utility) { AppCatalog.picture(path) }.value }
    }
}

struct DockSnippetsPanel:View {
    @ObservedObject var data:WidgetDay
    @ObservedObject var clipboard:Clipboard
    let close:()->Void
    @State private var text = ""
    @State private var editing:String?
    @State private var editingClip:Clip?
    @State private var invalid = false

    private var pins:[Clip] { clipboard.clips.filter { $0.pinned && $0.files.isEmpty && $0.picture == nil } }
    private var active:Bool { editing != nil || editingClip != nil }

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.bottom) {
                TextField(tr("Новий фрагмент","New snippet"),text:$text,axis:.vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                if active { Button(action:reset) { Image(systemName:"xmark") }.help(tr("Скасувати","Cancel")) }
                Button(action:save) { Image(systemName:active ? "checkmark":"plus") }
                    .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .help(active ? tr("Зберегти","Save"):tr("Додати","Add"))
            }
            if invalid {
                Text(tr("Перевір довжину та дублікати","Check for duplicate or oversized text","Проверь длину и дубликаты"))
                    .foregroundStyle(.orange).font(.caption)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:6) {
                    ForEach(data.state.snippets,id:\.self) { line in
                        HStack {
                            DockAction(title:line,symbol:"doc.on.doc") { clipboard.put(text:line);close() }
                            edit { reset();editing = line;text = line }
                            Button {
                                if editing == line { reset() }
                                data.removeSnippet(line)
                            } label: { Image(systemName:"minus.circle") }.buttonStyle(.plain).help(tr("Забрати","Remove"))
                        }
                    }
                    if !pins.isEmpty {
                        Text(tr("Закріплені","Pinned","Закреплённые")).font(.caption).foregroundStyle(.secondary)
                            .padding(.top,5)
                        ForEach(pins) { clip in
                            HStack {
                                DockAction(title:String(clip.text.prefix(260)),symbol:"pin.fill") {
                                    if clipboard.copy(clip) { close() }
                                }
                                edit { reset();editingClip = clip;text = clip.text }
                            }
                        }
                    }
                }
            }
        }
    }
    private func edit(_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Image(systemName:"pencil") }.buttonStyle(.plain).help(tr("Редагувати","Edit","Изменить"))
    }
    private func save() {
        if let editingClip {
            guard clipboard.editText(editingClip,as:text) else { invalid = true;return }
        } else {
            let next = text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !next.isEmpty,next.count <= 6000 else { invalid = true;return }
            if let editing { data.removeSnippet(editing) }
            data.addSnippet(next)
        }
        reset()
    }
    private func reset() { editing = nil;editingClip = nil;text = "";invalid = false }
}
