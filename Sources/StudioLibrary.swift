import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Quartz

struct StudioLibrary:View {
    @ObservedObject var center:StudioCenter
    @State private var filter:StudioRecord.Kind?
    @State private var query = ""
    @State private var dropping = false
    private var current:[StudioRecord] {
        center.records.filter { row in
            (filter == nil || row.kind == filter) && (query.isEmpty || row.name.localizedCaseInsensitiveContains(query))
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:19) {
            HStack(spacing:12) {
                Text(tr("Студія","Studio","Студия")).font(.system(size:27,weight:.bold))
                Spacer()
                Button { center.choose() } label:{ Label(tr("Відкрити…","Open…","Открыть…"),systemImage:"folder") }
                Button { center.perform(.editPaste) } label:{ Label(tr("Вставити","Paste"),systemImage:"doc.on.clipboard") }
                Button(action:center.openSettings) { Image(systemName:"slider.horizontal.3") }
                    .help(tr("Налаштування","Settings"))
            }.controlSize(.large)
            if let warning = center.warning {
                HStack {
                    Label(warning,systemImage:"exclamationmark.triangle.fill").font(.callout)
                    Spacer()
                    Button { center.warning = nil } label:{ Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(10).background(.orange.opacity(0.14),in:.rect(cornerRadius:11))
            }
            HStack(spacing:9) {
                ForEach(center.options.commands) { item in
                    StudioShortcutCard(command:item,perform:center.perform)
                }
            }
            HStack(spacing:10) {
                Label(tr("Запис","Record","Запись"),systemImage:"record.circle").fontWeight(.medium).foregroundStyle(.secondary)
                ForEach([StudioCommand.recordArea,.recordScreen,.gif]) { cmd in
                    Button { center.perform(cmd) } label:{ Label(cmd.title,systemImage:cmd.symbol) }
                }
                Spacer()
                Menu {
                    Button(action:center.showRecordings) {
                        Label(tr("Папка оригіналів запису","Show original recordings","Папка исходных записей"),systemImage:"folder")
                    }
                    Divider()
                    ForEach([StudioCommand.previous,.pinPaste,.clear]) { command in
                        Button { center.perform(command) } label:{ Label(command.title,systemImage:command.symbol) }
                    }
                } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
            }.controlSize(.regular).padding(13).background(.primary.opacity(0.055),in:.rect(cornerRadius:13))
            Divider()
            HStack(spacing:10) {
                Picker("",selection:$filter) {
                    Text(tr("Усі","All")).tag(nil as StudioRecord.Kind?)
                    Text(tr("Знімки","Images","Снимки")).tag(Optional(StudioRecord.Kind.photo))
                    Text("GIF").tag(Optional(StudioRecord.Kind.gif))
                    Text(tr("Відео","Video","Видео")).tag(Optional(StudioRecord.Kind.movie))
                }.labelsHidden().pickerStyle(.segmented).frame(width:300)
                Spacer()
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Пошук","Search"),text:$query).textFieldStyle(.plain)
                }.padding(.horizontal,9).frame(maxWidth:184,minHeight:26).background(.primary.opacity(0.08),in:Capsule())
                Menu {
                    Button(tr("За створенням","Date created","По дате создания")) { center.options.newestEdit = false }
                    Button(tr("За змінами","Last edited","По дате изменения")) { center.options.newestEdit = true }
                } label:{ Image(systemName:"arrow.up.arrow.down") }.menuStyle(.borderlessButton).fixedSize()
            }
            if current.isEmpty {
                VStack(spacing:11) {
                    Image(systemName:"photo.on.rectangle.angled").font(.system(size:38,weight:.regular)).foregroundStyle(.secondary)
                    Text(center.options.limit == 0 ? tr("Історію вимкнено","History off","История выключена"):
                         !center.records.isEmpty ? tr("Нічого не знайдено","Nothing found","Ничего не найдено"):
                         tr("Перетягни зображення або відео","Drop an image or video here","Перетащи сюда снимок или видео"))
                        .font(.system(size:15,weight:.medium))
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(.primary.opacity(0.025),in:.rect(cornerRadius:18))
                    .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.secondary.opacity(0.28),style:StrokeStyle(lineWidth:1,dash:[6,5])))
            } else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:164),spacing:14)],alignment:.leading,spacing:19) {
                        ForEach(current) { item in
                            StudioHistoryTile(center:center,item:item)
                        }
                    }.padding(3)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }.padding(22).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(.background)
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.blue.opacity(dropping ? 0.85:0),lineWidth:3))
            .onDrop(of:[UTType.fileURL],isTargeted:$dropping) { inputs in
                for input in inputs.prefix(10) {
                    input.loadObject(ofClass:NSURL.self) { object,_ in
                        if let url = object as? URL { DispatchQueue.main.async { center.open(url) } }
                    }
                }
                return !inputs.isEmpty
            }
    }
}

struct StudioShortcutCard:View {
    let command:StudioCommand
    let perform:(StudioCommand)->Void
    @State private var inside = false
    private var color:Color {
        switch command {
        case .region:.blue
        case .display:.indigo
        case .recognition:.teal
        case .previous:.orange
        case .quick:.pink
        default:.purple
        }
    }
    var body:some View {
        Button { perform(command) } label:{
            VStack(spacing:10) {
                Image(systemName:command.symbol).font(.system(size:24,weight:.medium))
                    .symbolRenderingMode(.hierarchical).foregroundStyle(color)
                    .frame(height:32)
                Text(command.title).font(.system(size:12,weight:.semibold))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.83)
                    .frame(height:31)
            }.frame(maxWidth:.infinity,minHeight:99)
                .background(color.opacity(inside ? 0.19:0.09),in:.rect(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(color.opacity(inside ? 0.47:0.13)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { inside = $0 }.help(command.title)
    }
}

private struct StudioHistoryTile:View {
    let center:StudioCenter
    let item:StudioRecord
    @State private var preview:CGImage?
    @State private var inside = false
    private var url:URL? { center.isOriginal(item) ? nil:center.vault.paths.image(item) }
    var body:some View {
        Button { center.openRecord(item) } label:{
            VStack(alignment:.leading,spacing:7) {
                GeometryReader { g in
                    ZStack(alignment:.bottomTrailing) {
                        RoundedRectangle(cornerRadius:11).fill(.secondary.opacity(0.12))
                        if let preview {
                            Image(decorative:preview,scale:1).resizable().interpolation(.high).scaledToFit()
                                .frame(width:g.size.width,height:g.size.height)
                        }
                        if item.kind != .photo || item.editable {
                            Image(systemName:item.editable ? "square.3.layers.3d":item.kind == .gif ? "photo.stack":"play.fill")
                                .font(.caption.bold()).padding(6).foregroundStyle(.white).background(.black.opacity(0.55),in:Circle()).padding(6)
                        }
                    }.clipShape(.rect(cornerRadius:11))
                        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(StudioInk.blue.opacity(inside ? 1:0),lineWidth:2))
                }.aspectRatio(1.52,contentMode:.fit)
                Text(item.name).font(.system(size:12,weight:.medium)).lineLimit(1)
                Text((center.options.newestEdit ? item.updated:item.created).formatted(date:.abbreviated,time:.shortened))
                    .foregroundStyle(.secondary).font(.system(size:11))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { inside = $0 }
            .task(id:item.generation) {
                let source = center.vault.paths.preview(item)
                let result = await Task.detached(priority:.utility) { StudioRaster.image(source,maxSide:550) }.value
                if !Task.isCancelled { preview = result }
            }
            .contextMenu {
                Button(tr("Відкрити","Open")) { center.openRecord(item) }
                if !center.isOriginal(item) {
                    Button(tr("Скопіювати","Copy")) { center.copyRecord(item) }
                    Button(StudioAction.save.title) { center.exportRecord(item) }
                }
                if item.kind == .photo {
                    if center.cloud.active {
                        Button(StudioAction.upload.title) { center.flatRecord(item) { center.cloud.offer(StudioOutput(image:$0,scale:1)) } }
                    }
                    Button(StudioAction.pin.title) { center.flatRecord(item) { center.pin($0) } }
                    Button(StudioAction.recognize.title) { center.flatRecord(item) { center.quickRead($0) } }
                }
                if let url {
                    Button("Quick Look") { center.preview(url) }
                    Button(StudioAction.share.title) {
                        if let win = center.library { center.share([url],id:item.id,window:win) }
                    }
                    Button(tr("Показати у Finder","Show in Finder","Показать в Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Divider()
                Button(tr("Прибрати з історії…","Remove from history…","Убрать из истории…"),role:.destructive) { center.clear(item) }
            }
            .onDrag { url.flatMap { NSItemProvider(object:$0 as NSURL) } ?? NSItemProvider() }
    }
}
