import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Files on their way from one place to another. Only their paths are stored, like on the shelf.
/// What a browser drags has no file yet, so the bubble keeps such pictures in a folder of its own.
@MainActor
final class Bubble: ObservableObject {
    private static let key = "panel.bubble.files"
    @Published private(set) var files: [URL] = []
    @Published private(set) var pictures: [URL: NSImage] = [:]
    /// How many files an app still has to write.
    @Published private(set) var arriving = 0
    /// The app didn't write them after all.
    var disappointed: () -> Void = {}
    /// A file arrived when nobody waited for it any more.
    var surprised: () -> Void = {}
    /// Changes when the user closes the bubble. What was on its way then isn't wanted.
    private var round = 0
    /// Counts the drops, for the animation.
    @Published private(set) var drops = 0

    // What the window shows. The controller changes these.
    @Published var shown = false
    @Published var targeted = false
    @Published var hovered = false
    @Published var listed = false
    /// The files hang on the mouse right now.
    @Published var away = false
    /// The bubble bursts instead of shrinking back.
    @Published var bursts = false
    @Published var pops = 0
    /// The middle of the bubble or of its list, and the window around it, both on the screen.
    @Published var middle = CGPoint.zero
    @Published var frame = CGRect.zero
    /// The mouse that called the bubble. It grows out of there.
    @Published var origin = CGPoint.zero

    let folder: URL
    private let defaults: UserDefaults
    private let manager = FileManager.default
    private lazy var queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchly/Bubble", isDirectory: true),
         defaults: UserDefaults = .standard) {
        self.folder = folder
        self.defaults = defaults
        files = (defaults.stringArray(forKey: Self.key) ?? []).filter { $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        files.forEach(picture)
        sweep()
    }

    var isEmpty: Bool { files.isEmpty && arriving == 0 }

    /// A picture or a promised file that exists only for the bubble.
    func isOwn(_ url: URL) -> Bool { url.path.hasPrefix(folder.path + "/") }
    var hasOwn: Bool { files.contains(where: isOwn) }
    private func exists(_ url: URL) -> Bool { manager.fileExists(atPath: url.path) }
    private func save() { defaults.set(files.map(\.path), forKey: Self.key) }

    /// Own copies that nobody took back for a week. They go to the Trash, because an app may have remembered only their place.
    private func sweep(now: Date = Date()) {
        for piece in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            let born = (try? piece.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
            if now.timeIntervalSince(born) > 7 * 86_400, !files.contains(where: { $0.path.hasPrefix(piece.path + "/") }) { try? manager.trashItem(at: piece, resultingItemURL: nil) }
        }
    }

    // MARK: Files come in

    func add(_ urls: [URL]) {
        var seen = Set(files.map(\.path))
        let new = urls.filter(\.isFileURL).map { URL(fileURLWithPath: $0.path) }.filter { exists($0) && seen.insert($0.path).inserted }
        guard !urls.isEmpty else { return }
        drops += 1
        guard !new.isEmpty else { return }
        files += new
        new.forEach(picture)
        save()
    }

    /// Takes whatever was dropped. Returns false if there was nothing to keep.
    func take(from board: NSPasteboard) -> Bool {
        let found = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter(exists)
        if !found.isEmpty {
            add(found)
            return true
        }
        if let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty {
            receive(promises)
            return true
        }
        guard let data = Clipboard.picture(on: board), let place = place() else { return false }
        let url = place.appendingPathComponent(tr("Зображення", "Picture") + ".png")
        guard (try? data.write(to: url)) != nil else { return false }
        add([url])
        return true
    }

    /// Every drop gets a folder of its own, so that files keep their names.
    private func place() -> URL? {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (try? manager.createDirectory(at: place, withIntermediateDirectories: true)) == nil ? nil : place
    }

    private func receive(_ promises: [NSFilePromiseReceiver]) {
        guard let place = place() else { return }
        let round = round
        drops += 1
        for promise in promises {
            var waits = true
            arriving += 1
            let arrived = { [weak self] in
                guard let self, waits else { return }
                waits = false
                arriving -= 1
                if isEmpty { disappointed() }
            }
            promise.receivePromisedFiles(atDestination: place, options: [:], operationQueue: queue) { [weak self] url, error in
                // An app can promise the same picture in several formats and leave some of them empty.
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                let whole = error == nil && (values?.isDirectory == true || (values?.fileSize ?? 0) > 0)
                Task { @MainActor [weak self] in
                    defer { arrived() }
                    guard let self, whole else { return }
                    guard round == self.round else { try? manager.trashItem(at: url, resultingItemURL: nil); return }
                    add([url])
                    if !shown { surprised() }
                }
            }
            // Some apps never keep their promise.
            Task {
                try? await Task.sleep(for: .seconds(90))
                arrived()
            }
        }
    }

    private func picture(_ url: URL) {
        Task { [weak self] in
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 64, height: 64), scale: 2, representationTypes: .thumbnail)
            request.iconMode = true
            let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            self?.pictures[url] = image ?? NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    // MARK: Files go out

    /// An app has taken the files. What it couldn't move stays in the bubble.
    func taken(_ urls: [URL], _ operation: NSDragOperation, keeps: Bool) async {
        guard !operation.isEmpty else { return }
        if operation.contains(.move) {
            // The Finder needs a moment.
            for _ in 0..<12 where urls.contains(where: exists) { try? await Task.sleep(for: .milliseconds(120)) }
            remove(urls.filter { !exists($0) })
        } else if !keeps { remove(urls) }
    }

    /// Forgets files. The originals stay where they are.
    func remove(_ urls: [URL]) {
        files.removeAll(where: urls.contains)
        for url in urls { pictures[url] = nil }
        save()
    }

    /// The user closed the bubble.
    func empty() {
        round += 1
        discard(files)
    }

    /// Throws files out of the bubble. Its own copies go to the Trash, because nobody else has them.
    func discard(_ urls: [URL]) {
        for url in urls where isOwn(url) { try? manager.trashItem(at: url, resultingItemURL: nil) }
        remove(urls)
    }

    /// Files can disappear while they wait.
    func checked() -> [URL] {
        let gone = files.filter { !exists($0) }
        if !gone.isEmpty { remove(gone) }
        return files
    }
}

/// A round window near the mouse, above everything else.
@MainActor
final class BubblePanel: GlassPanel {
    // The app in front keeps the keyboard.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the bubble when the mouse shakes files, and moves files in and out of it.
@MainActor
final class BubbleController: NSObject {
    let bubble: Bubble
    let watcher: DragWatcher
    let panel = BubblePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Puts files on the shelf of the notch.
    var toShelf: ([URL]) -> Void = { _ in }
    var animated: () -> Bool = { true }
    var options = PanelOptions.Bubble() {
        didSet {
            watcher.strength = options.shake
            watcher.enabled = options.enabled
            if !options.enabled, bubble.shown { hide() }
        }
    }
    private let surface = BubbleSurface()
    private var hiding: DispatchWorkItem?
    private var shrinking: DispatchWorkItem?
    private var outside: Any?
    private var service: NSSharingService?

    static let side: CGFloat = 108, margin: CGFloat = 46
    /// Files count as dropped a little beside the circle too.
    static let reach: CGFloat = side / 2 + 20

    init(bubble: Bubble? = nil, watcher: DragWatcher? = nil) {
        let bubble = bubble ?? Bubble(), watcher = watcher ?? DragWatcher()
        self.bubble = bubble
        self.watcher = watcher
        super.init()
        panel.title = "Notchly"
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = surface
        surface.owner = self
        surface.registerForDraggedTypes(DragWatcher.types)
        let host = NSHostingView(rootView: BubbleView(bubble: bubble, owner: self))
        host.sizingOptions = []
        host.frame = surface.bounds
        host.autoresizingMask = [.width, .height]
        surface.addSubview(host)
        watcher.shaken = { [weak self] in self?.summon(to: $0) }
        watcher.ended = { [weak self] in self?.dragEnded() }
        bubble.disappointed = { [weak self] in self?.hide() }
        bubble.surprised = { [weak self] in self?.restore() }
    }

    /// Files that were waiting when Notchly quit are back at the edge of the screen.
    func restore() {
        guard options.enabled, !bubble.files.isEmpty, let area = NSScreen.main?.visibleFrame else { return }
        show(at: CGPoint(x: area.maxX - Self.side / 2 - 24, y: area.midY), from: CGPoint(x: area.maxX, y: area.midY))
    }

    // MARK: Coming and going

    func summon(to mouse: CGPoint) {
        guard options.enabled else { return }
        Haptics.tap(.firm)
        if bubble.shown, hypot(mouse.x - bubble.middle.x, mouse.y - bubble.middle.y) < Self.side * 1.4 { return }
        let area = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? .zero
        // Above and to the right of the mouse, where the dragged icon doesn't cover it. Near an edge it takes the other side.
        let half = Self.side / 2 + 10
        let x = mouse.x + 92 + half > area.maxX ? mouse.x - 92 : mouse.x + 92
        let y = mouse.y + 62 + half > area.maxY ? mouse.y - 62 : mouse.y + 62
        let middle = CGPoint(x: min(area.maxX - half, max(area.minX + half, x)), y: min(area.maxY - half, max(area.minY + half, y)))
        if bubble.shown {
            hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { [weak self] in self?.show(at: middle, from: mouse) }
        } else { show(at: middle, from: mouse) }
    }

    private func around(_ middle: CGPoint) -> CGRect {
        let side = Self.side + 2 * Self.margin
        return CGRect(x: (middle.x - side / 2).rounded(), y: (middle.y - side / 2).rounded(), width: side, height: side)
    }

    func show(at middle: CGPoint, from mouse: CGPoint) {
        hiding?.cancel()
        hiding = nil
        shrinking?.cancel()
        still {
            bubble.listed = false
            bubble.away = false
            bubble.bursts = false
            bubble.targeted = false
            bubble.origin = mouse
            bubble.middle = middle
        }
        place(around(middle))
        panel.orderFrontRegardless()
        panel.joinDesktops()
        animate(.spring(response: 0.42, dampingFraction: 0.62)) { bubble.shown = true }
    }

    func hide(burst: Bool = false) {
        guard bubble.shown else { return }
        closeList()
        bubble.hovered = false
        bubble.bursts = burst
        if burst, animated() { bubble.pops += 1 }
        animate(burst ? .easeOut(duration: 0.24) : .easeIn(duration: 0.15)) { bubble.shown = false }
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (burst ? 0.42 : 0.17), execute: work)
    }

    private func animate(_ animation: Animation, _ change: () -> Void) {
        if animated() { withAnimation(animation, change) } else { still(change) }
    }
    private func still(_ change: () -> Void) {
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain, change)
    }

    /// The window and the place of the bubble inside it change together, so nothing jumps.
    private func place(_ frame: CGRect) {
        still { bubble.frame = frame }
        panel.setFrame(frame, display: true)
        surface.layoutSubtreeIfNeeded()
    }

    /// Nobody needs an empty bubble once the button is up. A drop itself arrives a moment later.
    func dragEnded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, bubble.isEmpty, !bubble.targeted, !watcher.carrying else { return }
            hide()
        }
    }

    // MARK: The list

    static func listSize(_ count: Int) -> CGSize {
        CGSize(width: 268, height: 52 + CGFloat(min(5, max(1, count))) * BubbleRow.height + 52)
    }

    func toggleList() {
        guard !bubble.checked().isEmpty else { return hide() }
        if bubble.listed { return closeList() }
        shrinking?.cancel()
        let size = Self.listSize(bubble.files.count), old = bubble.middle
        let area = (panel.screen ?? NSScreen.main)?.visibleFrame.insetBy(dx: 10, dy: 10) ?? .zero
        let middle = CGPoint(x: min(area.maxX - size.width / 2, max(area.minX + size.width / 2, old.x)),
                             y: min(area.maxY - size.height / 2, max(area.minY + size.height / 2, old.y)))
        home = old
        let list = CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height).insetBy(dx: -30, dy: -30)
        place(list.union(around(old)).integral)
        animate(.spring(response: 0.44, dampingFraction: 0.76)) {
            bubble.listed = true
            bubble.middle = middle
        }
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeList() }
        }
    }
    /// Where the circle was before it became a list.
    private var home = CGPoint.zero

    func closeList() {
        guard bubble.listed else { return }
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        animate(.spring(response: 0.38, dampingFraction: 0.82)) {
            bubble.listed = false
            bubble.middle = home
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, bubble.shown, !bubble.listed else { return }
            place(around(bubble.middle))
        }
        shrinking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func move(by step: CGSize) {
        let middle = CGPoint(x: bubble.middle.x + step.width, y: bubble.middle.y + step.height)
        still { bubble.middle = middle }
        place(around(middle))
    }

    /// A bubble that was pushed over the edge comes back.
    func moved() {
        guard let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let half = Self.side / 2 + 6
        let middle = CGPoint(x: min(area.maxX - half, max(area.minX + half, bubble.middle.x)), y: min(area.maxY - half, max(area.minY + half, bubble.middle.y)))
        guard middle != bubble.middle else { return }
        place(around(bubble.middle).union(around(middle)))
        animate(.spring(response: 0.4, dampingFraction: 0.7)) { bubble.middle = middle }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, bubble.shown, !bubble.listed, bubble.middle == middle else { return }
            place(around(middle))
        }
    }

    /// The small drops come out while the mouse is over the bubble or over one of them.
    func hover(_ mouse: CGPoint?) {
        let near = mouse.map { hypot($0.x - bubble.middle.x, $0.y - bubble.middle.y) < Self.side / 2 + (bubble.hovered ? 32 : 0) } ?? false
        if near != bubble.hovered { bubble.hovered = near }
    }

    // MARK: Files

    /// The files that are still there. A bubble whose files all disappeared goes too.
    func current() -> [URL] {
        let files = bubble.checked()
        if bubble.isEmpty { hide() }
        return files
    }

    func accepts(_ point: CGPoint) -> Bool {
        if bubble.listed {
            let size = Self.listSize(bubble.files.count)
            return CGRect(x: bubble.middle.x - size.width / 2, y: bubble.middle.y - size.height / 2, width: size.width, height: size.height).contains(point)
        }
        return hypot(point.x - bubble.middle.x, point.y - bubble.middle.y) <= Self.reach
    }

    func target(_ on: Bool) {
        guard on != bubble.targeted else { return }
        if on { Haptics.tap() }
        animate(.spring(response: 0.3, dampingFraction: 0.6)) { bubble.targeted = on }
    }

    func drop(_ board: NSPasteboard) -> Bool {
        target(false)
        guard bubble.take(from: board) else { return false }
        if bubble.listed { relist() }
        return true
    }

    /// The list grows and shrinks with the number of files.
    private func relist() {
        guard bubble.listed else { return }
        if bubble.files.isEmpty { return hide() }
        let size = Self.listSize(bubble.files.count)
        let list = CGRect(x: bubble.middle.x - size.width / 2, y: bubble.middle.y - size.height / 2, width: size.width, height: size.height)
        place(bubble.frame.union(list.insetBy(dx: -30, dy: -30)).integral)
    }

    func dragBegan() {
        animate(.easeOut(duration: 0.18)) { bubble.away = true }
    }

    func dragFinished(_ files: [URL], _ operation: NSDragOperation) {
        if operation.isEmpty { return animate(.spring(response: 0.35, dampingFraction: 0.6)) { bubble.away = false } }
        Task {
            await bubble.taken(files, operation, keeps: options.keeps)
            if operation.contains(.move) { follow(files) }
            // An empty bubble bursts as it is, without inviting new files.
            if bubble.isEmpty { return hide(burst: true) }
            animate(.spring(response: 0.35, dampingFraction: 0.6)) { bubble.away = false }
            relist()
        }
    }

    /// The Finder can take its time to move something: a big file, or a question about an older one with the same name.
    private func follow(_ files: [URL]) {
        Task { [weak self] in
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, bubble.shown, bubble.files.contains(where: files.contains) else { return }
                let before = bubble.files.count
                if current().count < before, bubble.listed { relist() }
            }
        }
    }

    func remove(_ url: URL) {
        animate(.spring(response: 0.34, dampingFraction: 0.85)) { bubble.discard([url]) }
        if bubble.isEmpty { hide(burst: true) } else { relist() }
    }

    func clear() {
        hide(burst: true)
        // The files are still visible while the bubble bursts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !bubble.shown else { return }
            bubble.empty()
        }
    }

    /// Without a choice these take everything.
    func shelve(_ chosen: [URL]? = nil) {
        let files = chosen ?? current()
        guard !files.isEmpty else { return }
        if files.count == bubble.files.count { hide() }
        toShelf(files)
        bubble.remove(files)
        relist()
    }

    func airDrop(_ chosen: [URL]? = nil) {
        let files = chosen ?? current()
        guard !files.isEmpty, let sender = NSSharingService(named: .sendViaAirDrop), sender.canPerform(withItems: files) else { return NSSound.beep() }
        closeList()
        NSApp.activate(ignoringOtherApps: true)
        service = sender
        sender.perform(withItems: files)
    }

    /// Everything that can be done with the files, for a right click.
    func menu(for files: [URL]) -> NSMenu {
        let menu = NSMenu()
        chosen = files
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        add(tr("Показати у Finder", "Show in Finder"), "magnifyingglass", #selector(menuReveal))
        add(tr("Надіслати через AirDrop", "Send via AirDrop"), "dot.radiowaves.left.and.right", #selector(menuAirDrop))
        let picker = NSSharingServicePicker(items: files), share = picker.standardShareMenuItem
        share.title = tr("Поділитися…", "Share…")
        // The menu item doesn't keep the picker alive.
        self.picker = picker
        menu.addItem(share)
        add(tr("Перекласти у «Файли»", "Move to Files"), "tray.and.arrow.down", #selector(menuShelve))
        menu.addItem(.separator())
        add(tr("Прибрати бульбашку", "Close the bubble"), "xmark", #selector(menuClear))
        return menu
    }
    private var chosen: [URL] = []
    private var picker: NSSharingServicePicker?
    @objc private func menuReveal() { NSWorkspace.shared.activateFileViewerSelecting(chosen) }
    @objc private func menuAirDrop() { airDrop(chosen) }
    @objc private func menuShelve() { shelve(chosen) }
    @objc private func menuClear() { clear() }
}

/// Takes the files that are dropped on the bubble.
@MainActor
final class BubbleSurface: NSView {
    weak var owner: BubbleController?

    private var tracker: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        tracker = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { owner?.hover(NSEvent.mouseLocation) }
    override func mouseMoved(with event: NSEvent) { owner?.hover(NSEvent.mouseLocation) }
    override func mouseExited(with event: NSEvent) { owner?.hover(nil) }

    private func answer(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let owner, owner.bubble.shown, !(sender.draggingSource is FileGripView),
              owner.accepts(window?.convertPoint(toScreen: sender.draggingLocation) ?? .zero) else {
            self.owner?.target(false)
            return []
        }
        owner.target(true)
        // The bubble only points to the files. A source must never think that they were moved.
        return [NSDragOperation.copy, .generic, .link].first { sender.draggingSourceOperationMask.contains($0) } ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { answer(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { answer(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.target(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        owner?.target(false)
        owner?.dragEnded()
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { owner?.drop(sender.draggingPasteboard) ?? false }
}
