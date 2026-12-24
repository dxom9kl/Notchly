import SwiftUI
import AppKit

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
        if widget == .lastCopy,let item = board.clips.filter({ !$0.pinned }).first ?? board.clips.first {
            if item.picture != nil { ClipPicture(clip:item).frame(width:unit,height:unit*0.87).clipShape(RoundedRectangle(cornerRadius:10)) }
            else {
                HStack(spacing:5) {
                    Image(systemName:item.kind.glyph).font(.system(size:unit*0.36))
                    Text(item.text).font(.system(size:unit*0.22,weight:.medium)).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
        } else {
            let count = widget == .snippets ? day.state.snippets.count:board.clips.count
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
    @State private var rules = false
    @State private var copied:UUID?
    @FocusState private var focus:Bool
    @AppStorage("dock.clipSize") private var width = 164.0
    private var matching:[Clip] {
        board.clips.filter { entry in
            (kind == nil || entry.kind == kind) && (!favorites || entry.pinned) &&
            (query.isEmpty || entry.text.localizedCaseInsensitiveContains(query) || (entry.app as NSString?)?.lastPathComponent.localizedCaseInsensitiveContains(query) == true)
        }
    }
    var body:some View {
        VStack(spacing:11) {
            HStack(spacing:10) {
                Button { rules.toggle() } label:{ Image(systemName:rules ? "chevron.left":"gearshape") }
                    .help(tr("Правила історії","History settings"))
                if !rules {
                    TextField(tr("Пошук у буфері","Search clipboard"),text:$query).textFieldStyle(.roundedBorder)
                        .focused($focus).onSubmit { if let first = matching.first { copy(first) } }
                    Picker("",selection:$kind) {
                        Text(tr("Усі типи","All types")).tag(Clip.Kind?.none)
                        ForEach(Clip.Kind.allCases,id:\.self) { k in Label(k.label,systemImage:k.glyph).tag(Optional(k)) }
                    }.frame(maxWidth:145).labelsHidden()
                    Toggle(isOn:$favorites) { Image(systemName:"pin.fill") }.toggleStyle(.button)
                    Slider(value:$width,in:128...270,step:8).frame(width:72)
                }
                Spacer()
                Toggle(tr("Історія","History"),isOn:Binding(get:{ board.recording },set:board.setRecording))
                    .toggleStyle(.switch).controlSize(.small)
            }
            if rules { settings }
            else if matching.isEmpty {
                ContentUnavailableView(board.denied ? tr("Немає доступу","Clipboard access denied"):tr("Тут порожньо","No items"),
                                       systemImage:"clipboard",description:Text(board.recording ? tr("Скопіюй щось або зміни фільтри.","Copy something or change filters."):
                                            tr("Увімкни історію для нових копій.","Enable history to keep new copies.")))
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing:10) {
                        ForEach(matching) { item in card(item) }
                    }
                }
            }
        }.onAppear { focus = true }
    }
    private func copy(_ clip:Clip) {
        board.copy(clip)
        copied = clip.id
        if board.policy.closeAfterCopy { close() }
    }
    private func card(_ item:Clip) -> some View {
        VStack(spacing:8) {
            HStack {
                if let app = item.app { ClipSourceIcon(path:app) }
                Image(systemName:item.kind.glyph)
                Spacer()
                if item.picture == nil {
                    Button { board.togglePin(item) } label: {
                        Image(systemName:item.pinned ? "pin.fill":"pin").foregroundStyle(item.pinned ? Color.yellow:Color.secondary)
                    }
                }
                Button { board.remove(item) } label:{ Image(systemName:"xmark") }
            }.buttonStyle(.plain).font(.system(size:11))
            Button { copy(item) } label: {
                ZStack(alignment:.topLeading) {
                    if item.picture != nil {
                        ClipPicture(clip:item).frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                    } else if let value = Clip.hex(item.text) {
                        RoundedRectangle(cornerRadius:9).fill(Color(dock:value)).overlay { Text(item.text).font(.callout.monospaced()).padding(5).background(.black.opacity(0.54),in:Capsule()) }
                    } else {
                        Text(item.text.prefix(350)).lineLimit(7).multilineTextAlignment(.leading)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).clipShape(RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(tr("Копіювати","Copy"))
            HStack {
                Text(item.date,style:.time)
                Spacer()
                if copied == item.id { Image(systemName:"checkmark").foregroundStyle(.mint) }
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(11).frame(width:min(270,max(128,width)),height:178).background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:15))
    }
    private var settings:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Toggle(tr("Файли та папки","Files & folders"),isOn:$board.policy.files)
                    Toggle(tr("Зображення","Images"),isOn:$board.policy.images)
                    Toggle(tr("Закривати після копіювання","Close after copy"),isOn:$board.policy.closeAfterCopy)
                }
                HStack {
                    Picker(tr("Зберігати","Keep"),selection:$board.policy.retention) {
                        Text(tr("До виходу","Until quit")).tag(0)
                        Text("10 min").tag(600)
                        Text("1 h").tag(3600)
                        Text("24 h").tag(86400)
                    }.fixedSize()
                    Stepper("\(board.policy.limit) "+tr("карток","items"),value:$board.policy.limit,in:10...500,step:10)
                    Spacer()
                    Button(tr("Очистити незакріплені","Clear unpinned")) { board.clear() }
                }
                Divider()
                Button(tr("Не записувати копії з програми…","Exclude an app…")) {
                    let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]
                    panel.directoryURL = URL(fileURLWithPath:"/Applications"); panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { for url in panel.urls { board.policy.exclusions.insert(url.path) } }
                }
                ForEach(board.policy.exclusions.sorted(),id:\.self) { path in
                    HStack {
                        Text(URL(fileURLWithPath:path).lastPathComponent);Spacer()
                        Button { board.policy.exclusions.remove(path) } label:{ Image(systemName:"minus.circle") }
                    }
                }
                Text(tr("Закріплений текст і посилання на файли зберігаються локально. Інша історія зникає після виходу.",
                        "Pinned text and file references stay on this Mac. Other history clears on quit.")).font(.caption).foregroundStyle(.secondary)
            }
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
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.bottom) {
                TextField(tr("Новий фрагмент","New snippet"),text:$text,axis:.vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                Button { data.addSnippet(text); text = "" } label: { Image(systemName:"plus") }.disabled(text.isEmpty)
            }
            ScrollView {
                ForEach(data.state.snippets,id:\.self) { line in
                    HStack {
                        DockAction(title:line,symbol:"doc.on.doc") { clipboard.put(text:line); close() }
                        Button { data.removeSnippet(line) } label: { Image(systemName:"minus.circle") }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
