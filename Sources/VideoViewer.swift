import AppKit
import AVKit
import AVFoundation

/// Keyboard shortcuts belong to this window only. In particular, nothing
/// intercepts the space bar when Notchly is running in the menu bar.
private final class PlaybackWindow:NSWindow {
    var handleKey:((NSEvent) -> Bool)?

    private func route(_ event:NSEvent) -> Bool {
        event.type == .keyDown && isKeyWindow && attachedSheet == nil &&
        !(firstResponder is NSTextView) && handleKey?(event) == true
    }

    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.modifierFlags.contains(.command),route(event) { return true }
        return super.performKeyEquivalent(with:event)
    }

    override func sendEvent(_ event:NSEvent) {
        if !route(event) { super.sendEvent(event) }
    }
}

@MainActor
final class VideoViewer:NSObject, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate {
    private let panel = PlaybackWindow(contentRect:.init(x:0,y:0,width:850,height:478),
        styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
    private let screenBounds:(NSScreen?) -> CGRect
    private let view = AVPlayerView()
    private let player = AVPlayer()
    private var files = [URL]()
    private var index = 0
    private var preparing:Task<Void,Never>?
    private var status:NSKeyValueObservation?
    private var ended:NSObjectProtocol?
    private var failed:NSObjectProtocol?
    private weak var errorSheet:NSWindow?
    private let edit:(URL,Double) -> Void
    var closed:() -> Void = {}

    init(screenBounds:@escaping (NSScreen?) -> CGRect, edit:@escaping (URL,Double) -> Void) {
        self.screenBounds = screenBounds
        self.edit = edit
        super.init()
        panel.isReleasedWhenClosed = false
        panel.tabbingMode = .disallowed
        panel.collectionBehavior = [.fullScreenPrimary]
        panel.delegate = self
        panel.handleKey = { [weak self] in self?.handle($0) ?? false }
        panel.toolbarStyle = .unifiedCompact
        let toolbar = NSToolbar(identifier:"Notchly.Video")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        panel.toolbar = toolbar
        panel.backgroundColor = .black
        panel.contentMinSize = .init(width:340,height:190)
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.showsSharingServiceButton = true
        view.allowsMagnification = true
        view.player = player
        panel.contentView = view
    }

    /// One Finder selection is one queue, not a set of simultaneous players.
    func open(_ urls:[URL]) {
        let selection = urls.filter(VideoFormat.accepts).map(\.standardizedFileURL)
        guard !selection.isEmpty else { return }
        if selection != files || index != 0 || (player.currentItem == nil && preparing == nil) {
            files = selection
            load(0)
        } else if reachedEnd {
            restart()
        }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    private func load(_ next:Int) {
        guard files.indices.contains(next) else { return }
        reset()
        index = next
        let url = files[next]
        panel.title = url.lastPathComponent
        panel.representedURL = url
        if !panel.isVisible { fit(.init(width:850,height:478)) }
        preparing = Task { @MainActor [weak self] in
            do {
                let asset = VideoFormat.asset(url)
                guard try await asset.load(.isPlayable),
                      let track = try await asset.loadTracks(withMediaType:.video).first else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                let (size,transform) = try await track.load(.naturalSize,.preferredTransform)
                try Task.checkCancellation()
                guard let self else { return }
                preparing = nil
                fit(CGRect(origin:.zero,size:size).applying(transform).standardized.size)
                play(AVPlayerItem(asset:asset))
            } catch {
                guard !Task.isCancelled else { return }
                self?.unavailable()
            }
        }
    }

    private func play(_ item:AVPlayerItem) {
        status = item.observe(\.status,options:[.new]) { [weak self] item,_ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.unavailable()
            }
        }
        ended = NotificationCenter.default.addObserver(forName:AVPlayerItem.didPlayToEndTimeNotification,
            object:item,queue:.main) { [weak self,weak item] _ in
                MainActor.assumeIsolated {
                    guard let self, let item, self.player.currentItem === item else { return }
                    self.load(self.index+1)
                }
            }
        failed = NotificationCenter.default.addObserver(forName:AVPlayerItem.failedToPlayToEndTimeNotification,
            object:item,queue:.main) { [weak self,weak item] _ in
                MainActor.assumeIsolated {
                    guard let self, let item, self.player.currentItem === item else { return }
                    self.unavailable()
                }
            }
        player.replaceCurrentItem(with:item)
        player.play()
    }

    private func reset() {
        preparing?.cancel()
        preparing = nil
        status = nil
        if let ended { NotificationCenter.default.removeObserver(ended);self.ended = nil }
        if let failed { NotificationCenter.default.removeObserver(failed);self.failed = nil }
        if let sheet = errorSheet {
            errorSheet = nil
            panel.endSheet(sheet,returnCode:.abort)
        }
        player.pause()
        player.replaceCurrentItem(with:nil)
    }

    private var reachedEnd:Bool {
        guard let item = player.currentItem, item.duration.isNumeric else { return false }
        return player.currentTime() >= item.duration
    }

    private func restart() {
        player.seek(to:.zero,toleranceBefore:.zero,toleranceAfter:.zero)
        player.play()
    }

    /// Default seek tolerances can snap a paused clip back to the same
    /// keyframe on every press, even when the requested time is seconds away.
    static func skip(_ player:AVPlayer, by seconds:Double) {
        let time = player.currentTime().seconds
        guard let length = player.currentItem?.duration.seconds, length.isFinite,
              time.isFinite, seconds.isFinite else { return }
        let target = CMTime(seconds:min(length,max(0,time + seconds)),preferredTimescale:600)
        player.seek(to:target,toleranceBefore:.zero,toleranceAfter:.zero)
    }

    static func size(for video:CGSize, in area:CGSize) -> CGSize {
        let limit = CGSize(width:min(1120,area.width),height:min(850,area.height))
        guard video.width.isFinite,video.height.isFinite,video.width > 0,video.height > 0 else { return limit }
        let scale = min(limit.width/video.width,limit.height/video.height,max(1,720/video.width))
        return .init(width:min(limit.width,max(340,(video.width*scale).rounded())),
                     height:min(limit.height,max(190,(video.height*scale).rounded())))
    }

    private func fit(_ video:CGSize) {
        guard !panel.styleMask.contains(.fullScreen), !panel.inLiveResize else { return }
        let screen = panel.isVisible ? panel.screen : NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        let bounds = screenBounds(screen ?? NSScreen.main).insetBy(dx:16,dy:16)
        let area = panel.contentRect(forFrameRect:bounds).size
        let size = Self.size(for:video,in:area)
        var frame = panel.frameRect(forContentRect:CGRect(origin:.zero,size:size))
        frame.origin = CGPoint(x:bounds.midX-frame.width/2,y:bounds.midY-frame.height/2)
        panel.setFrame(frame.integral,display:true)
    }

    private func unavailable() {
        reset()
        let alert = NSAlert()
        alert.messageText = tr("Не вдалося відтворити відео","Can’t play this video","Не удалось воспроизвести видео")
        alert.informativeText = tr("Перевір, чи файл доступний та чи підтримує macOS цей кодек.",
            "Check that the file is available and macOS supports its codec.",
            "Проверь, доступен ли файл и поддерживает ли macOS его кодек.")
        alert.addButton(withTitle:tr("Закрити","Close","Закрыть"))
        alert.addButton(withTitle:tr("Показати у Finder","Show in Finder","Показать в Finder"))
        let url = files[index]
        errorSheet = alert.window
        alert.beginSheetModal(for:panel) { [weak self] response in
            guard let self, response != .abort, files[index] == url else { return }
            errorSheet = nil
            if response == .alertSecondButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            if index+1 < files.count { load(index+1) } else { panel.close() }
        }
    }

    func close() { panel.close() }
    func windowWillClose(_ notification:Notification) {
        reset()
        view.player = nil
        closed()
    }

    @objc private func editCurrent() {
        guard files.indices.contains(index) else { return }
        let time = player.currentTime().seconds
        edit(files[index],time.isFinite ? time:0)
        panel.close()
    }

    @objc private func chooseFile() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = VideoFormat.allCases.compactMap(\.type)
        picker.allowsMultipleSelection = true
        picker.beginSheetModal(for:panel) { [weak self] response in
            if response == .OK { self?.open(picker.urls) }
        }
    }

    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([files[index]]) }
    @objc private func defaults() { VideoDefaults.choose() }
    @objc private func pick(_ item:NSMenuItem) { load(item.tag) }

    /// Use the active layout for Latin shortcuts and the physical keys on
    /// Cyrillic layouts, just as in the Studio editor.
    static func shortcut(_ code:UInt16,letters:String?) -> String? {
        if let letters,letters.first?.isASCII == true { return letters.lowercased() }
        switch code {
        case 13: return "w"
        case 14: return "e"
        case 31: return "o"
        case 46: return "m"
        case 3: return "f"
        default: return nil
        }
    }

    private func handle(_ event:NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command,.option,.control,.shift])
        let key = Self.shortcut(event.keyCode,letters:event.charactersIgnoringModifiers)
        if flags == .command {
            switch key {
            case "w": panel.performClose(nil)
            case "o": chooseFile()
            case "e": editCurrent()
            default: return false
            }
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 49:
            if event.isARepeat { return true }
            if player.timeControlStatus == .paused {
                if reachedEnd { restart() } else { player.play() }
            } else { player.pause() }
        case 123,124:
            Self.skip(player,by:event.keyCode == 123 ? -5:5)
        case 53: if panel.styleMask.contains(.fullScreen) { panel.toggleFullScreen(nil) } else { panel.performClose(nil) }
        default:
            if key == "m" { player.isMuted.toggle() }
            else if key == "f" { panel.toggleFullScreen(nil) }
            else { return false }
        }
        return true
    }

    private static let studio = NSToolbarItem.Identifier("Notchly.Video.Studio")
    private static let more = NSToolbarItem.Identifier("Notchly.Video.More")
    func toolbarAllowedItemIdentifiers(_ toolbar:NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace,Self.studio,Self.more]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar:NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar:NSToolbar,itemForItemIdentifier id:NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag:Bool) -> NSToolbarItem? {
        if id == Self.studio {
            let item = NSToolbarItem(itemIdentifier:id)
            let label = tr("У Studio","Edit in Studio","В Studio")
            let button = NSButton(title:label,target:self,action:#selector(editCurrent))
            button.image = NSImage(systemSymbolName:"slider.horizontal.3",accessibilityDescription:nil)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            item.label = label
            item.toolTip = label + "  ⌘E"
            item.view = button
            return item
        }
        guard id == Self.more else { return nil }
        let item = NSMenuToolbarItem(itemIdentifier:id)
        item.label = tr("Дії з відео","Video actions","Действия с видео")
        item.image = NSImage(systemSymbolName:"ellipsis.circle",accessibilityDescription:item.label)
        item.showsIndicator = false
        item.menu = NSMenu()
        item.menu.delegate = self
        return item
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle:tr("Відкрити відео…","Open video…","Открыть видео…"),action:#selector(chooseFile),keyEquivalent:"o").target = self
        menu.addItem(withTitle:tr("Показати у Finder","Show in Finder","Показать в Finder"),action:#selector(reveal),keyEquivalent:"").target = self
        menu.addItem(withTitle:VideoDefaults.title,action:#selector(defaults),keyEquivalent:"").target = self
        if files.count > 1 {
            menu.addItem(.separator())
            for (number,url) in files.enumerated() {
                let item = menu.addItem(withTitle:url.lastPathComponent,action:#selector(pick(_:)),keyEquivalent:"")
                item.tag = number
                item.state = number == index ? .on:.off
                item.target = self
            }
        }
    }
}
