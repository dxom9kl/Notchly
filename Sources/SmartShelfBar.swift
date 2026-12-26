import SwiftUI

extension SmartShelf.Group {
    var title:String {
        switch self {
        case .all: tr("Усі","All files","Все файлы")
        case .pinned: tr("Закріплені","Pinned","Закреплённые")
        case .downloads: tr("Завантаження","Downloads","Загрузки")
        case .images: tr("Зображення","Images","Изображения")
        case .media: tr("Медіа","Audio & video","Аудио и видео")
        case .documents: tr("Документи","Documents","Документы")
        case .folders: tr("Папки","Folders","Папки")
        case .archives: tr("Архіви","Archives","Архивы")
        case .other: tr("Інші","Other","Другие")
        }
    }
    var symbol:String {
        switch self {
        case .all: "square.grid.2x2"
        case .pinned: "pin.fill"
        case .downloads: "arrow.down.circle"
        case .images: "photo"
        case .media: "play.rectangle"
        case .documents: "doc.text"
        case .folders: "folder"
        case .archives: "doc.zipper"
        case .other: "ellipsis"
        }
    }
}

struct SmartShelfBar: View {
    @ObservedObject var shelf:Shelf
    let toggle:() -> Void
    @State private var bytes:Int64?
    @FocusState private var searching:Bool
    private var pinned:Bool { !shelf.selected.isEmpty && shelf.selected.allSatisfy(shelf.isPinned) }

    var body:some View {
        VStack(spacing:6) {
            HStack(spacing:8) {
                Button(action:toggle) {
                    HStack(spacing:6) {
                        Image(systemName:"chevron.left").font(.system(size:10,weight:.bold))
                        Text("Smart Shelf").font(.system(size:13,weight:.semibold,design:.rounded))
                    }.padding(.horizontal,10).frame(height:27).tile(in:Capsule())
                }.keySpot("files.compact",round:14,act:toggle)
                    .help(tr("Компактна полиця","Compact shelf","Компактная полка"))
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Назва або розширення","Name or extension","Имя или расширение"),text:$shelf.filter.query)
                        .textFieldStyle(.plain).font(.system(size:12)).focused($searching)
                        .onSubmit {
                            if let first = shelf.visible.first { shelf.select(first) }
                            searching = false
                        }
                        .onChange(of:searching) { _,focused in
                            if focused { NotificationCenter.default.post(name:.init("NotchlyKeyboard"),object:nil) }
                        }
                        .onChange(of:shelf.searchRequested,initial:true) { _,needed in
                            guard needed else { return }
                            NotificationCenter.default.post(name:.init("NotchlyKeyboard"),object:nil)
                            searching = true
                            shelf.searchRequested = false
                        }
                        .help(tr("Пошук на полиці","Find on shelf","Поиск на полке") + "  ⌘F")
                    if !shelf.filter.query.isEmpty {
                        Button { shelf.filter.query = "" } label: {
                            Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                        }.accessibilityLabel(tr("Очистити пошук","Clear search","Очистить поиск"))
                    }
                }.padding(.horizontal,10).frame(height:27).tile(in:Capsule())
                action("copy","doc.on.doc",tr("Скопіювати шляхи","Copy paths","Скопировать пути")) {
                    shelf.copyPaths(shelf.selected)
                }
                action("archive",shelf.archiving ? "stop.circle.fill":"doc.zipper",
                       shelf.archiving ? tr("Скасувати ZIP","Cancel ZIP","Отменить ZIP") :
                           tr("Створити ZIP…","Create ZIP…","Создать ZIP…"),active:shelf.archiving) {
                    shelf.archive(shelf.selected)
                }
                action("pin",pinned ? "pin.slash.fill":"pin.fill",pinned ?
                       tr("Відкріпити","Unpin","Открепить") : tr("Закріпити","Pin","Закрепить"),active:pinned) {
                    shelf.togglePins(shelf.selected)
                }
            }.frame(height:28)
            HStack(spacing:3) {
                ForEach(SmartShelf.Group.allCases,id:\.self) { group in
                    let active = shelf.filter.group == group
                    Button { shelf.filter.group = group } label: {
                        Image(systemName:group.symbol)
                            .font(.system(size:11.5,weight:.semibold))
                            .frame(width:27,height:23)
                            .foregroundStyle(active ? obLilac : .white.opacity(0.67))
                            .background(active ? obLilac.opacity(0.19):.clear,in:Capsule())
                            .contentShape(Capsule())
                    }.help(group.title).accessibilityLabel(group.title)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .keySpot("files.filter." + group.rawValue,round:11) { shelf.filter.group = group }
                }
                Spacer(minLength:1)
                Text(shelf.filter.group.title).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(obLilac)
                if let bytes {
                    Text("· " + ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file))
                        .foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                        .help(tr("Розмір вибраних файлів","Size of selected files","Размер выбранных файлов"))
                }
            }.font(.system(size:11,weight:.semibold)).frame(height:24)
        }
        .task(id:shelf.selected) {
            bytes = nil
            let total = await ShelfActions.totalBytes(Array(shelf.selected))
            if !Task.isCancelled { bytes = total }
        }
    }

    private func action(_ id:String, _ symbol:String, _ label:String, active:Bool = false, perform:@escaping () -> Void) -> some View {
        let disabled = shelf.selected.isEmpty && !active
        return Button(action:perform) {
            Group {
                if id == "archive" && !active { Text("ZIP").font(.system(size:10.5,weight:.bold,design:.rounded)) }
                else { Image(systemName:symbol).font(.system(size:13,weight:.semibold)) }
            }
                .foregroundStyle(active ? obLilac : .white).frame(width:27,height:27)
                .tile(in:Circle()).contentShape(Circle())
        }.disabled(disabled).opacity(disabled ? 0.38:1)
            .help(label).accessibilityLabel(label).keySpot("files." + id,round:14,act:perform)
    }
}
