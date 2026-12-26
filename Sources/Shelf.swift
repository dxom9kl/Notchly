import AppKit
import SwiftUI

private let shelfTint = Color(red: 185/255, green: 162/255, blue: 1)

private func shelfHold(_ held: Bool) {
    NotificationCenter.default.post(name: Notification.Name("NotchlyHold"), object: held)
}

/// Only paths are stored. No file is moved or removed when an item leaves the shelf,
/// except pictures from the clipboard, which exist only for the shelf.
@MainActor
final class Shelf: NSObject, ObservableObject, NSSharingServiceDelegate {
    private static let key = "Obriy.shelf.paths", downloadsKey = "panel.shelf.downloads"
    private static let pinKey = "panel.shelf.pins"
    private static let downloadLimit = 6
    private static let pastedFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.object(forInfoDictionaryKey:"NotchlyPreview") as? Bool == true ? "Notchly Preview/Pasted":"Notchly/Pasted", isDirectory:true)
    @Published private(set) var items: [URL] = []
    @Published private(set) var selected: Set<URL> = []
    @Published private(set) var notice: (uk: String, en: String)?
    @Published fileprivate private(set) var refresh = 0
    /// Paths of the downloads that came here by themselves, the newest first.
    private var downloads:[String]
    private let defaults: UserDefaults
    private var anchor: URL?
    private var dismissal: Task<Void, Never>?
    private var service: NSSharingService?
    private var pendingPastes = 0
    @Published private(set) var pinned = Set<String>()
    @Published private(set) var visible: [URL] = []
    @Published var searchRequested = false
    @Published var filter = SmartShelf() {
        didSet { if filter != oldValue { updateVisible() } }
    }
    @Published private(set) var archiving = false
    private var archiveTask: Task<Void,Never>?

    func clearFilter() {
        if searchRequested { searchRequested = false }
        if filter != SmartShelf() { filter = SmartShelf() }
    }

    private func updateVisible() {
        visible = filter.visible(items, pinned:pinned, downloads:Set(downloads))
        selected.formIntersection(visible)
        if let anchor, !visible.contains(anchor) { self.anchor = nil }
    }

    /// The Dock has an independent filter but always shares the same pins and files.
    func ordered(_ group: SmartShelf.Group) -> [URL] {
        if filter.group == group && filter.query.isEmpty { return visible }
        return SmartShelf(group:group).visible(items, pinned:pinned, downloads:Set(downloads))
    }

    func isPinned(_ url:URL) -> Bool { pinned.contains(url.path) }

    func togglePins(_ urls:Set<URL>) {
        let paths = Set(items.filter(urls.contains).map(\.path))
        guard !paths.isEmpty else { return }
        if paths.isSubset(of:pinned) {
            pinned.subtract(paths)
            // Keep explicitly unpinned downloads as manual shelf items.
            downloads.removeAll(where:paths.contains)
        } else { pinned.formUnion(paths) }
        save()
    }

    var count: Int { items.count }
    fileprivate var selection: [URL] { visible.filter(selected.contains) }

    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        downloads = defaults.stringArray(forKey: Shelf.downloadsKey) ?? []
        super.init()
        let paths = defaults.stringArray(forKey: Self.key) ?? []
        var seen = Set<String>()
        items = paths.filter { $0.hasPrefix("/") }.map {
            URL(fileURLWithPath: $0, isDirectory: $0.hasSuffix("/"))
        }.filter { seen.insert($0.path).inserted }
        pinned = Set(defaults.stringArray(forKey: Self.pinKey) ?? []).intersection(seen)
        updateVisible()
        if let first = visible.first { selected = [first] }
    }

    private func save() {
        let paths = items.map { $0.hasDirectoryPath && $0.path != "/" ? $0.path + "/" : $0.path }
        pinned.formIntersection(items.map(\.path))
        updateVisible()
        defaults.set(pinned.sorted(), forKey: Self.pinKey)
        defaults.set(paths, forKey: Self.key)
        defaults.set(downloads, forKey: Self.downloadsKey)
    }

    func add(_ urls: [URL]) {
        var seen = Set<String>()
        let incoming = urls.filter(\.isFileURL).map {
            URL(fileURLWithPath: $0.path, isDirectory: $0.hasDirectoryPath)
        }.filter { seen.insert($0.path).inserted }
        guard !incoming.isEmpty else { return }
        clearFilter()
        items = incoming + items.filter { !seen.contains($0.path) }
        // What the user adds stays until the user removes it.
        downloads.removeAll(where: seen.contains)
        selected = Set(incoming)
        anchor = incoming.first
        notice = nil
        refresh += 1
        save()
    }

    /// A copy that belongs to the shelf, for files that would disappear together with somebody else.
    func adopt(_ url: URL) -> URL {
        let name = url.deletingPathExtension().lastPathComponent, kind = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        var copy = Self.pastedFolder.appendingPathComponent(name + kind), number = 2
        while FileManager.default.fileExists(atPath: copy.path) {
            copy = Self.pastedFolder.appendingPathComponent("\(name) \(number)\(kind)")
            number += 1
        }
        do {
            try FileManager.default.createDirectory(at: Self.pastedFolder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch { return url }
    }

    /// Keeps the last few downloads at hand. Older ones leave the shelf, their files stay where they are.
    func add(download url: URL) {
        guard downloads.contains(url.path) || !items.contains(where: { $0.path == url.path }) else { return }
        downloads = [url.path] + downloads.filter { $0 != url.path }
        let old = Set(downloads.filter { !pinned.contains($0) }.dropFirst(Self.downloadLimit))
        downloads.removeAll(where:old.contains)
        items = [url] + items.filter { $0.path != url.path && !old.contains($0.path) }
        selected.formIntersection(items)
        refresh += 1
        save()
    }

    /// Adds copied files. A copied picture becomes a file first.
    func paste(from board: NSPasteboard = .general) {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            guard pendingPastes > 0 else { return add(urls) }
            pendingPastes += 1
            ClipboardImage.afterPending { [weak self] in
                guard let self else { return }
                pendingPastes -= 1
                add(urls)
            }
        } else if let picture = Clipboard.picture(on: board) {
            let folder = Self.pastedFolder, name = tr("Зображення","Picture"), date = Date()
            pendingPastes += 1
            picture.process({ bytes in
                let stem = StudioNaming.base(StudioNaming.photo,name:name,date:date)
                // Two pastes in the same second must never replace the first file.
                return try? StudioNaming.write(bytes,folder:folder,stem:stem,ext:"png")
            }) { [weak self] url in
                guard let self else { return }
                pendingPastes -= 1
                if let url { add([url]) } else { message("Не вдалося зберегти зображення", "Couldn’t save the picture") }
            }
        } else if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny {
            message("Дозволь доступ до буфера в Системних параметрах", "Allow access to the clipboard in System Settings")
        } else {
            message("Спершу скопіюй файл або зображення", "Copy a file or a picture first")
        }
    }

    func select(_ url: URL, modifiers: NSEvent.ModifierFlags = []) {
        guard visible.contains(url) else { return }
        if modifiers.contains(.shift) {
            selected = SmartShelf.range(in:visible, anchor:anchor, end:url)
        } else {
            anchor = url
            if modifiers.contains(.command) {
                if selected.contains(url) { selected.remove(url) } else { selected.insert(url) }
            } else {
                selected = [url]
            }
        }
    }

    func toggleAll() {
        selected = selected.count == visible.count ? [] : Set(visible)
        anchor = visible.first
    }

    func removeReference(_ url:URL) { removeReferences([url]) }
    func removeReferences(_ urls:Set<URL>) {
        let paths = Set(urls.map(\.path))
        trashPasted(items.filter { paths.contains($0.path) })
        items.removeAll { paths.contains($0.path) }
        selected.formIntersection(items)
        if let anchor, !items.contains(anchor) { self.anchor = nil }
        downloads.removeAll { paths.contains($0) }
        save()
    }

    /// Pictures that were pasted here have no other place, so they go to the Trash with their card.
    private func trashPasted(_ urls: some Sequence<URL>) {
        for url in urls where url.deletingLastPathComponent().path == Self.pastedFolder.path {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    func removeSelected() {
        trashPasted(selected)
        downloads.removeAll { path in selected.contains { $0.path == path } }
        items.removeAll(where: selected.contains)
        selected = []
        anchor = nil
        notice = nil
        save()
    }

    fileprivate func choose() {
        shelfHold(true)
        defer { shelfHold(false) }
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = true
        dialog.allowsMultipleSelection = true
        dialog.prompt = tr("Додати", "Add")
        dialog.title = tr("Додати на полицю", "Add to Shelf")
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .OK { add(dialog.urls) }
    }

    private func message(_ uk: String, _ en: String) {
        success = false
        dismissal?.cancel()
        notice = (uk, en)
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    func copyPaths(_ choice:Set<URL>) {
        let urls = items.filter(choice.contains)
        guard !urls.isEmpty else { return }
        showResult(ShelfActions.copyPaths(urls),
                   tr("Шляхи скопійовано", "Paths copied", "Пути скопированы"),
                   tr("Не вдалося скопіювати шляхи", "Couldn’t copy paths", "Не удалось скопировать пути"))
    }

    func archive(_ choice:Set<URL>) {
        if let archiveTask { archiveTask.cancel(); return }
        let urls = items.filter(choice.contains)
        guard !urls.isEmpty else { return }
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.canCreateDirectories = true
        dialog.title = tr("Куди зберегти архів?", "Where should the archive go?", "Куда сохранить архив?")
        dialog.prompt = tr("Створити ZIP", "Create ZIP", "Создать ZIP")
        shelfHold(true)
        defer { shelfHold(false) }
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let folder = dialog.url else { return }
        archiving = true
        archiveTask = Task { [weak self] in
            defer { self?.archiving = false; self?.archiveTask = nil }
            do {
                let url = try await ShelfActions.archive(urls, in:folder)
                // A long archive can finish after the user moved to a new selection.
                guard let self else { return }
                if selected == choice && filter == SmartShelf() { add([url]) }
                else {
                    downloads.removeAll { $0 == url.path }
                    items = [url] + items.filter { $0.path != url.path }
                    save()
                }
                showResult(true,tr("ZIP на полиці", "ZIP added to shelf", "ZIP на полке"),"")
            } catch is CancellationError { return }
            catch {
                self?.showResult(false,"",tr("Не вдалося створити ZIP", "Couldn’t create ZIP", "Не удалось создать ZIP"))
            }
        }
    }

    @Published private(set) var success = false
    private func showResult(_ ok:Bool, _ done:String, _ failure:String) {
        let label = ok ? done:failure
        message(label,label)
        success = ok
    }

    fileprivate func checkedSelection() -> [URL] {
        let urls = selection
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            refresh += 1
            message("Деякі оригінали недоступні. Перевір вибір.", "Some originals are unavailable. Check your selection.")
            return []
        }
        return urls
    }

    fileprivate func open() {
        guard let url = checkedSelection().first else { return }
        if !NSWorkspace.shared.open(url) { message("Не вдалося відкрити файл", "Couldn’t open the file") }
    }

    fileprivate func reveal() {
        let files = checkedSelection()
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    fileprivate func airDrop() { _ = offerAirDrop(selected) }

    func shareable(_ choice: Set<URL>) -> [URL] {
        let files = items.filter(choice.contains)
        guard files.count == choice.count,files.allSatisfy({ FileManager.default.fileExists(atPath:$0.path) }) else { return [] }
        return files
    }
    @discardableResult
    func offerAirDrop(_ choice:Set<URL>) -> Bool {
        guard service == nil else { return false }
        let files = shareable(choice)
        guard !files.isEmpty else {
            if !choice.isEmpty { message("Деякі оригінали недоступні. Перевір вибір.", "Some originals are unavailable. Check your selection.") }
            return false
        }
        guard let sender = NSSharingService(named: .sendViaAirDrop), sender.canPerform(withItems: files) else {
            message("AirDrop зараз недоступний для цього вибору", "AirDrop isn’t available for this selection")
            return false
        }
        NSApp.activate(ignoringOtherApps: true)
        service = sender
        sender.delegate = self
        sender.perform(withItems: files)
        return true
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        service = nil
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        service = nil
        if (error as NSError).code != NSUserCancelledError {
            message("Не вдалося надіслати через AirDrop", "Couldn’t send via AirDrop")
        }
    }
}

struct ShelfPage: View {
    @ObservedObject var shelf: Shelf
    @ObservedObject var downloads: Downloads
    let keys: KeyPilot
    let smart: Bool
    let toggle: () -> Void
    static let smartHeight: CGFloat = 220

    var body: some View {
        let transfers = shelf.filter.showsTransfers ? downloads.items : []
        VStack(spacing: 6) {
            if smart { SmartShelfBar(shelf:shelf, toggle:toggle) }
            if shelf.items.isEmpty && downloads.items.isEmpty {
                empty.frame(maxHeight:.infinity)
            } else {
                toolbar
                if shelf.visible.isEmpty && transfers.isEmpty {
                    VStack(spacing: 8) {
                        Text(tr("Нічого не знайдено", "No matching files", "Ничего не найдено")).foregroundStyle(.secondary)
                        Button(tr("Скинути фільтри","Clear filters","Сбросить фильтры")) { shelf.clearFilter() }
                            .foregroundStyle(shelfTint).keySpot("files.clear") { shelf.clearFilter() }
                    }.font(.system(size: 12, weight: .medium)).frame(maxHeight:.infinity)
                } else {
                    let names = transfers.map { "download:\($0.id)" } + shelf.visible.map { "file:" + $0.path }
                    KeyScroll(keys: keys, grid: KeyGrid(ids: names, columns: 2), top: shelf.visible.first.map { "file:" + $0.path }) {
                        LazyVGrid(columns: [.init(.flexible(), spacing: 8), .init(.flexible())], spacing: 4) {
                            ForEach(transfers) { item in
                                DownloadCell(item: item) { downloads.cancel(item) }
                                    .keySpot("download:\(item.id)", round: 11, drop: { downloads.cancel(item) }) {}.id("download:\(item.id)")
                            }
                            ForEach(shelf.visible, id: \.self) { url in
                                ShelfCell(shelf: shelf, url: url)
                                    .keySpot("file:" + url.path, round: 11, mark: { shelf.select(url, modifiers: .command) }, drop: { shelf.select(url); shelf.removeSelected() }) { shelf.select(url); shelf.open() }
                                    .id("file:" + url.path)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 466, height: smart ? Self.smartHeight : SectionID.shelf.contentHeight)
        .buttonStyle(ShelfButton())
        .foregroundStyle(.white)
        .overlay(alignment: .bottom) {
            if let text = shelf.notice {
                Label(tr(text.uk, text.en), systemImage: shelf.success ? "checkmark.circle.fill":"exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(shelf.success ? obGreen : .orange)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.94), in: Capsule())
                    .padding(.bottom, 6).allowsHitTesting(false)
            }
        }
    }

    private var empty: some View {
        HStack(spacing: 24) {
            Image(nsImage: Hamster.folder).resizable().interpolation(.high).scaledToFit()
                .frame(width: 122, height: 100).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("Перетягни файли сюди", "Drop files here"))
                    .font(.system(size: 17, weight: .semibold))
                Text(tr("Перенеси їх у потрібну програму\nабо надішли через AirDrop.",
                        "Drag them into another app\nor share them via AirDrop."))
                    .foregroundStyle(.white.opacity(0.66)).font(.system(size: 12.5)).lineSpacing(2)
                HStack(spacing: 8) {
                    Button(action: shelf.choose) {
                        Label(tr("Вибрати файли", "Choose files"), systemImage: "plus")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.black).padding(.horizontal, 14).frame(height: 30)
                            .background(.white, in: Capsule())
                            .contentShape(Capsule())
                    }.keySpot("files.choose", first: true, round: 15, act: shelf.choose)
                    Button { shelf.paste() } label: {
                        Label(tr("Вставити", "Paste"), systemImage: "doc.on.clipboard")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 14).frame(height: 30)
                            .tile(in: Capsule())
                            .contentShape(Capsule())
                    }.help(pasteHint).keySpot("files.paste", round: 15) { shelf.paste() }
                    if !smart { smartButton }
                }.padding(.top, 3)
            }
        }
    }

    private var smartButton: some View {
        Button(action:toggle) {
            Image(systemName:"sparkles").font(.system(size:14,weight:.semibold))
                .foregroundStyle(shelfTint).frame(width:30,height:30)
                .background(shelfTint.opacity(0.14),in:Circle()).contentShape(Circle())
        }
        .help("Smart Shelf").accessibilityLabel("Smart Shelf")
        .keySpot("files.smart",round:15,act:toggle)
    }

    private var toolbar: some View {
        let all = !shelf.visible.isEmpty && shelf.selected.count == shelf.visible.count
        return HStack(spacing: 6) {
            if !smart { smartButton }
            Button(action: shelf.toggleAll) {
                HStack(spacing: 7) {
                    Image(systemName: all ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(shelfTint).font(.system(size: 16))
                    Text(shelf.selected.isEmpty ? tr("Вибрати всі", "Select all") :
                            tr("\(shelf.selected.count) з \(shelf.visible.count)", "\(shelf.selected.count) of \(shelf.visible.count)", "\(shelf.selected.count) из \(shelf.visible.count)"))
                        .font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.9)
                }.padding(.horizontal, 5).frame(height: 30).contentShape(Rectangle())
            }.help(all ? tr("Зняти вибір", "Deselect all") : tr("Вибрати всі файли", "Select all files"))
                .keySpot("files.all", round: 15, act: shelf.toggleAll)
                .disabled(shelf.visible.isEmpty).opacity(shelf.visible.isEmpty ? 0.42 : 1)
            Spacer(minLength: 0)
            Group {
                Button(action: shelf.reveal) { tool("magnifyingglass") }.keySpot("files.reveal", round: 15, act: shelf.reveal)
                    .accessibilityLabel(tr("Показати у Finder", "Show in Finder"))
                    .help(tr("Показати у Finder", "Show in Finder"))
                Button(action: shelf.removeSelected) { tool("xmark") }.keySpot("files.remove", round: 15, act: shelf.removeSelected)
                    .accessibilityLabel(tr("Прибрати з полиці", "Remove from shelf"))
                    .help(tr("Прибрати вибране з полиці. Оригінали залишаться на диску.",
                             "Remove from shelf. The original files stay on disk."))
                Button(action: shelf.airDrop) {
                    HStack(spacing: 5) {
                        Canvas { context, size in
                            let center = CGPoint(x: size.width / 2, y: size.height / 2)
                            for radius: CGFloat in [2, 4.5, 7] {
                                var arc = Path()
                                arc.addArc(center: center, radius: radius, startAngle: .degrees(126),
                                           endAngle: .degrees(414), clockwise: false)
                                context.stroke(arc, with: .color(.white), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                            }
                        }.frame(width: 16, height: 16)
                        Text("AirDrop").font(.system(size: 12, weight: .medium))
                    }
                        .padding(.horizontal, 11).frame(height: 30)
                        .contentShape(Capsule())
                }.help(tr("Надіслати через AirDrop", "Send via AirDrop")).keySpot("files.airdrop", round: 15, act: shelf.airDrop)
            }.disabled(shelf.selected.isEmpty).opacity(shelf.selected.isEmpty ? 0.42 : 1)
            Button { shelf.paste() } label: { tool("doc.on.clipboard") }.keySpot("files.paste", round: 15) { shelf.paste() }
                .accessibilityLabel(tr("Вставити з буфера", "Paste from the clipboard")).help(pasteHint)
            Button(action: shelf.choose) {
                Label(tr("Додати", "Add"), systemImage: "plus").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11).frame(height: 30).foregroundStyle(.black)
                    .background(.white, in: Capsule()).contentShape(Capsule())
            }.keySpot("files.add", round: 15, act: shelf.choose)
        }
        .frame(height: 30)
    }

    private var pasteHint: String {
        tr("Додати скопійовані файли або зображення  ⌘V", "Add copied files or a picture  ⌘V")
    }

    private func tool(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            .frame(width: 30, height: 30).contentShape(Circle())
    }
}

private struct ShelfButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
    private struct Content: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(.white.opacity(hovered && enabled ? 0.12 : 0), in: Capsule())
                .onHover { hovered = $0 }
        }
    }
}

/// A file that is still on its way.
private struct DownloadCell: View {
    let item: Downloads.Item
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            DownloadRing(share: item.share, side: 26, line: 3).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 12.5, weight: .medium))
                Text(status).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.56))
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Button(action: cancel) {
                Image(systemName: "xmark").font(.system(size: 10.5, weight: .bold)).frame(width: 24, height: 24).contentShape(Circle())
            }
            .foregroundStyle(.white.opacity(0.7)).help(tr("Скасувати завантаження", "Cancel the download"))
            .accessibilityLabel(tr("Скасувати завантаження", "Cancel the download"))
        }
        .padding(.leading, 9).padding(.trailing, 5).frame(height: 37)
        .background(obBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
        .help(item.name)
    }

    private var status: String {
        let done = FileIcon.size(item.done)
        guard item.total > 0 else { return done }
        let amount = tr("\(done) із \(FileIcon.size(item.total))", "\(done) of \(FileIcon.size(item.total))", "\(done) из \(FileIcon.size(item.total))")
        guard let seconds = item.seconds else { return amount }
        let left = seconds < 60 ? tr("\(Int(seconds.rounded(.up))) с", "\(Int(seconds.rounded(.up))) s", "\(Int(seconds.rounded(.up))) с") : PowerScene.duration(Int((seconds / 60).rounded(.up)))
        return amount + " · " + left
    }
}

private struct ShelfCell: View {
    @ObservedObject var shelf: Shelf
    let url: URL
    @State private var hovered = false
    @State private var image: NSImage?
    @State private var missing = false
    private var selected: Bool { shelf.selected.contains(url) }

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if missing {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc")
                }
            }.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).font(.system(size: 12.5, weight: .medium))
                Text(missing ? tr("Оригінал недоступний", "Original unavailable") : url.deletingLastPathComponent().lastPathComponent)
                    .font(.system(size: 11)).foregroundStyle(missing ? Color.orange : .white.opacity(0.56))
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if shelf.isPinned(url) {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(shelfTint)
            }
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16)).foregroundStyle(selected ? shelfTint : .white.opacity(hovered ? 0.8 : 0.25))
        }
        .padding(.horizontal, 9)
        .frame(height: 37)
        .background(selected ? shelfTint.opacity(hovered ? 0.22 : 0.15) : .white.opacity(hovered ? 0.09 : 0),
                    in: RoundedRectangle(cornerRadius: 11))
        .overlay(ShelfDragSurface(shelf: shelf, url: url))
        .onHover { hovered = $0 }
        .help(url.path + "\n" + tr("Подвійний клік відкриває файл. ⌘ або ⇧ для вибору кількох файлів.",
                                    "Double-click to open. Hold ⌘ or ⇧ to select multiple files."))
        .task(id: shelf.refresh) {
            missing = !FileManager.default.fileExists(atPath: url.path)
            if !missing { image = NSWorkspace.shared.icon(forFile: url.path) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(url.lastPathComponent)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { shelf.select(url, modifiers: .command) }
        .accessibilityAction(named: Text(tr("Відкрити", "Open"))) { shelf.select(url); shelf.open() }
    }
}

private struct ShelfDragSurface: NSViewRepresentable {
    let shelf: Shelf
    let url: URL
    func makeNSView(context: Context) -> ShelfDragView { ShelfDragView() }
    func updateNSView(_ view: ShelfDragView, context: Context) {
        view.shelf = shelf
        view.url = url
    }
}

private final class ShelfDragView: NSView, NSDraggingSource {
    weak var shelf: Shelf?
    var url: URL?
    private var origin: NSPoint?
    private var collapseOnRelease = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let shelf, let url else { return }
        let p = convert(event.locationInWindow, from: nil)
        origin = p
        collapseOnRelease = false
        if event.modifierFlags.contains(.control) {
            origin = nil
            rightMouseDown(with: event)
        } else if event.clickCount == 2 {
            origin = nil
            shelf.select(url)
            shelf.open()
        } else if p.x > bounds.maxX - 36 || event.modifierFlags.contains(.command) {
            shelf.select(url, modifiers: .command)
        } else if event.modifierFlags.contains(.shift) {
            shelf.select(url, modifiers: .shift)
        } else if shelf.selected.contains(url) {
            collapseOnRelease = true
        } else {
            shelf.select(url)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if collapseOnRelease, let url, origin != nil { shelf?.select(url) }
        origin = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let shelf, let origin, let url, shelf.selected.contains(url) else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x-origin.x, point.y-origin.y) > 4 else { return }
        self.origin = nil
        let files = shelf.checkedSelection()
        guard !files.isEmpty else { return }
        let items = files.map { file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            let rect = NSRect(x: point.x-20, y: point.y-20, width: 40, height: 40)
            item.setDraggingFrame(rect, contents: NSWorkspace.shared.icon(forFile: file.path))
            return item
        }
        shelfHold(true)
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Inside Notchly only the bubble takes them.
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        shelfHold(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let shelf, let url else { return }
        if !shelf.selected.contains(url) { shelf.select(url) }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if shelf.selected.count == 1 { add(tr("Відкрити", "Open"), #selector(openOriginal)) }
        add(tr("Показати у Finder", "Show in Finder"), #selector(revealOriginals))
        add(tr("Надіслати через AirDrop", "Send via AirDrop"), #selector(shareFiles))
        add(shelf.selected.allSatisfy(shelf.isPinned) ? tr("Відкріпити", "Unpin", "Открепить") : tr("Закріпити", "Pin", "Закрепить"), #selector(pinSelection))
        add(tr("Копіювати шляхи", "Copy paths", "Скопировать пути"), #selector(copySelectionPaths))
        add(shelf.archiving ? tr("Скасувати ZIP","Cancel ZIP","Отменить ZIP") : tr("Створити ZIP…","Create ZIP…","Создать ZIP…"), #selector(archiveSelection))
        let sharePicker = NSSharingServicePicker(items: shelf.selection)
        let shareItem = sharePicker.standardShareMenuItem
        shareItem.title = tr("Поділитися…", "Share…")
        menu.addItem(shareItem)
        menu.addItem(.separator())
        add(tr("Прибрати з полиці", "Remove from Shelf"), #selector(removeReferences))
        shelfHold(true)
        defer { shelfHold(false) }
        withExtendedLifetime(sharePicker) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    @objc private func pinSelection() { if let shelf { shelf.togglePins(shelf.selected) } }
    @objc private func copySelectionPaths() { if let shelf { shelf.copyPaths(shelf.selected) } }
    @objc private func archiveSelection() { if let shelf { shelf.archive(shelf.selected) } }
    @objc private func openOriginal() { shelf?.open() }
    @objc private func revealOriginals() { shelf?.reveal() }
    @objc private func shareFiles() { shelf?.airDrop() }
    @objc private func removeReferences() { shelf?.removeSelected() }
}
