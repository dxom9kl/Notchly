import SwiftUI
import AppKit
import Combine

@MainActor
final class FinderResults:ObservableObject {
    @Published private(set) var urls:[URL] = []
    @Published private(set) var running = false
    private var query:NSMetadataQuery?
    private var subscription:AnyCancellable?
    /// iCloud Drive, Google Drive and the others keep their files in the Library, where only apps have anything else to look for.
    static func shows(_ path:String) -> Bool {
        !path.contains("/.") && (!path.contains("/Library/") || path.contains("/Library/Mobile Documents/") || path.contains("/Library/CloudStorage/"))
    }
    func run(_ text:String, recent:Bool) {
        stop()
        let search = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard recent || !search.isEmpty else { return }
        let task = NSMetadataQuery()
        let predicate:NSPredicate
        if recent {
            let since = Date(timeIntervalSinceNow:-14*86400) as NSDate
            predicate = NSPredicate(format:"kMDItemLastUsedDate > %@ AND NOT (kMDItemContentTypeTree == 'com.apple.application')",since)
        } else { predicate = NSPredicate(format:"%K CONTAINS[cd] %@",NSMetadataItemFSNameKey,String(search.prefix(120))) }
        task.predicate = predicate
        task.sortDescriptors = [NSSortDescriptor(key:"kMDItemLastUsedDate",ascending:false)]
        task.searchScopes = [NSMetadataQueryUserHomeScope]
        subscription = NotificationCenter.default.publisher(for:.NSMetadataQueryDidFinishGathering,object:task)
            .receive(on:DispatchQueue.main).sink { [weak self,weak task] _ in
                guard let self,let task,self.query === task else { return }
                task.disableUpdates()
                var found = [URL]()
                for index in 0..<min(task.resultCount,2000) where found.count < 140 {
                    guard let item = task.result(at:index) as? NSMetadataItem,let path = item.value(forAttribute:NSMetadataItemPathKey) as? String,
                          Self.shows(path) else { continue }
                    found.append(URL(fileURLWithPath:path))
                }
                task.stop()
                urls = found
                running = false
            }
        query = task
        running = task.start()
    }
    func stop() {
        subscription = nil
        query?.stop(); query = nil
        running = false; urls = []
    }
}

struct SearchFilesPanel:View {
    @ObservedObject var shelf:Shelf
    let recent:Bool
    let close:()->Void
    @StateObject private var results = FinderResults()
    @State private var query = ""
    @State private var missing = false
    @FocusState private var focus:Bool
    var body:some View {
        VStack(spacing:10) {
            HStack {
                TextField(tr("Файл або папка…","File or folder…"),text:$query).textFieldStyle(.roundedBorder).focused($focus)
                    .onSubmit { if let url = results.urls.first { open(url) } }
                if results.running { ProgressView().controlSize(.small) }
            }
            if missing { Text(tr("Файл недоступний.","File unavailable.","Файл недоступен.")).foregroundStyle(.orange) }
            if !results.running && results.urls.isEmpty {
                Text(query.isEmpty && !recent ? tr("Пошук за назвою через Spotlight","Search filenames with Spotlight"):tr("Немає збігів","No matches"))
                    .foregroundStyle(.secondary).frame(maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(results.urls,id:\.self) { url in
                            HStack {
                                Button { open(url) } label: { DockFileCell(url:url) }
                                    .buttonStyle(.plain).onDrag { NSItemProvider(object:url as NSURL) }
                                Button { shelf.add([url]) } label:{ Image(systemName:"tray.and.arrow.down") }
                                    .help(tr("На полицю","Add to Shelf"))
                                Button { close(); NSWorkspace.shared.activateFileViewerSelecting([url]) } label:{ Image(systemName:"magnifyingglass") }
                                    .help(tr("Показати у Finder","Reveal in Finder"))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.onAppear { focus = true }.onDisappear { results.stop() }
            .task(id:query) {
                results.stop(); missing = false
                do { try await Task.sleep(for:.milliseconds(230)) } catch { return }
                results.run(query,recent:recent && query.isEmpty)
            }
    }
    private func open(_ url:URL) {
        guard FileManager.default.fileExists(atPath:url.path),NSWorkspace.shared.open(url) else { missing = true;return }
        close()
    }
}

struct DockFileFace:View {
    @ObservedObject var shelf: Shelf
    @ObservedObject var day:WidgetDay
    @ObservedObject var shots:Shots
    let widget:DockWidget
    let unit:CGFloat
    var body:some View {
        let count = widget == .history ? shots.items.count:widget == .links ? day.state.links.count:widget == .shelf ? shelf.items.count:0
        ZStack(alignment:.topTrailing) {
            Image(systemName:widget.symbol).font(.system(size:unit*0.53,weight:.medium))
                .symbolRenderingMode(.hierarchical).frame(width:unit*0.86,height:unit*0.86)
            if count > 0 {
                Text("\(count)").font(.system(size:unit*0.21,weight:.bold)).foregroundStyle(.white)
                    .frame(minWidth:unit*0.34,minHeight:unit*0.34).background(.indigo,in:Capsule())
            }
        }
    }
}

struct WidgetShelfPanel: View {
    @ObservedObject var shelf:Shelf
    let airdrop:Bool
    let close:()->Void
    @State private var chosen = Set<URL>()
    @State private var target = false
    @State private var failure = false
    @State private var group = SmartShelf.Group.all
    var body:some View {
        let listing = shelf.ordered(group)
        VStack(spacing:12) {
            HStack {
                Button { pick() } label: { Label(tr("Додати","Add"),systemImage:"plus") }
                Button { group = .all; shelf.paste() } label: { Label(tr("Вставити","Paste"),systemImage:"doc.on.clipboard") }
                Spacer()
                Menu {
                    Picker("Smart Shelf",selection:$group) {
                        ForEach(SmartShelf.Group.allCases,id:\.self) { item in
                            Label(item.title,systemImage:item.symbol).tag(item)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Image(systemName:group.symbol).foregroundStyle(group == .all ? Color.primary:obLilac)
                }.menuStyle(.borderlessButton).fixedSize().help(group.title).accessibilityLabel(group.title)
                Button { share() } label: { Label("AirDrop",systemImage:"airplayaudio") }
                    .disabled(chosen.isEmpty)
            }
            if failure { Text(tr("AirDrop недоступний.","AirDrop unavailable.")).foregroundStyle(.orange) }
            ZStack {
                if listing.isEmpty && group != .all {
                    Button(tr("Скинути фільтри","Clear filters","Сбросить фильтры")) { group = .all }
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if shelf.items.isEmpty {
                    VStack(spacing:12) {
                        Image(systemName:"tray.and.arrow.down.fill").font(.system(size:39)).foregroundStyle(Color(dock:0xaeaaff))
                        Text(tr("Перетягни файли сюди","Drop files here")).font(.headline)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:85),spacing:9)],spacing:9) {
                            ForEach(listing,id:\.self) { url in
                                Button {
                                    if chosen.contains(url) { chosen.remove(url) }
                                    else { chosen.insert(url) }
                                } label: {
                                    DockFileCell(url:url,grid:true)
                                        .overlay(alignment:.topTrailing) {
                                            if shelf.isPinned(url) {
                                                Image(systemName:"pin.fill").font(.system(size:10))
                                                    .foregroundStyle(obLilac).padding(4).background(.black.opacity(0.7),in:Circle())
                                            }
                                        }
                                        .background(.blue.opacity(chosen.contains(url) ? 0.27:0.02),in:RoundedRectangle(cornerRadius:11))
                                        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.blue.opacity(chosen.contains(url) ? 0.85:0)))
                                }.buttonStyle(.plain).onDrag { NSItemProvider(object:url as NSURL) }
                                .contextMenu {
                                    Button(tr("Відкрити","Open")) { close(); NSWorkspace.shared.open(url) }
                                    Button(tr("Показати у Finder","Reveal in Finder")) { close(); NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                    let selection:Set<URL> = chosen.contains(url) ? chosen:[url]
                                    Button(selection.allSatisfy(shelf.isPinned) ? tr("Відкріпити","Unpin","Открепить") :
                                        tr("Закріпити","Pin","Закрепить")) { shelf.togglePins(selection) }
                                    Button(tr("Копіювати шляхи","Copy paths","Скопировать пути")) { shelf.copyPaths(selection) }
                                    Button(shelf.archiving ? tr("Скасувати ZIP","Cancel ZIP","Отменить ZIP") :
                                        tr("Створити ZIP…","Create ZIP…","Создать ZIP…")) { shelf.archive(selection) }
                                    Button(tr("Прибрати з полиці","Remove from Shelf")) { shelf.removeReference(url); chosen.remove(url) }
                                }
                            }
                        }.padding(8)
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.white.opacity(target ? 0.8:0.15),style:StrokeStyle(lineWidth:1,dash:[5])))
                .background(.blue.opacity(target ? 0.14:0),in:RoundedRectangle(cornerRadius:15))
                .onDrop(of:[.fileURL],isTargeted:$target) { providers in
                    DockTransfer.urls(providers) { accepted in group = .all; shelf.add(accepted); chosen = Set(accepted) }
                }
            HStack {
                Button(tr("Вибрати все","Select all")) { chosen = Set(listing) }
                Spacer()
                Text("\(chosen.count) / \(listing.count)").foregroundStyle(.secondary)
                Button(tr("Прибрати","Remove","Убрать")) {
                    shelf.removeReferences(chosen)
                    chosen.removeAll()
                }.disabled(chosen.isEmpty)
            }.buttonStyle(.borderless)
        }.overlay(alignment:.bottom) {
            if let notice = shelf.notice {
                Text(tr(notice.uk,notice.en)).font(.system(size:12,weight:.semibold))
                    .foregroundStyle(shelf.success ? obGreen : .orange).lineLimit(1).minimumScaleFactor(0.85)
                    .padding(.horizontal,12).padding(.vertical,7).background(.black.opacity(0.92),in:Capsule())
                    .allowsHitTesting(false)
            }
        }.onAppear { if airdrop && shelf.items.count == 1 { chosen = Set(shelf.items) } }
            .onChange(of:listing) { _,items in chosen.formIntersection(items);failure = false }
    }
    private func pick() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = true
        NSApp.activate(ignoringOtherApps:true)
        if panel.runModal() == .OK { group = .all; shelf.add(panel.urls); chosen = Set(panel.urls) }
    }
    private func share() {
        failure = !shelf.offerAirDrop(chosen)
    }
}

struct WidgetLinksPanel:View {
    @ObservedObject var day:WidgetDay
    let close:()->Void
    @State private var address = ""
    @State private var label = ""
    private var site:URL? { DockSearch.link(address) }
    var body:some View {
        VStack(spacing:9) {
            HStack {
                VStack {
                    TextField("https://",text:$address).onSubmit { add() }
                    TextField(tr("Підпис","Label","Подпись"),text:$label).onSubmit { add() }
                }.textFieldStyle(.roundedBorder)
                Button(action:add) { Image(systemName:"plus") }.disabled(site == nil)
            }
            ScrollView {
                LazyVStack {
                    ForEach(day.state.links,id:\.self) { link in
                        HStack {
                            DockAction(title:day.title(link),symbol:"globe",detail:link.host ?? link.path) {
                                if let url = DockSearch.link(link.absoluteString) { close();NSWorkspace.shared.open(url) }
                            }.onDrag { NSItemProvider(object:link as NSURL) }.help(link.absoluteString)
                            Menu {
                                Button(tr("Перейменувати","Rename","Переименовать")) {
                                    label = day.title(link);address = link.absoluteString
                                }
                                Button(tr("Вгору","Move up","Выше")) { day.moveLink(link,by:-1) }
                                    .disabled(day.state.links.first == link)
                                Button(tr("Вниз","Move down","Ниже")) { day.moveLink(link,by:1) }
                                    .disabled(day.state.links.last == link)
                                Divider()
                                Button(tr("Прибрати","Remove","Убрать")) { day.removeLink(link) }
                            } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
            }
        }
    }
    private func add() {
        if let site { day.addLink(site,label:label);address = "";label = "" }
    }
}
