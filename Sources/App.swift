import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

@MainActor
final class NotchlyDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var controller: IslandController!
    private lazy var hotKeys = HotKeys()
    private let commandTab = CommandTab()
    private var menuBar: MenuBar!
    private var pendingFiles: [URL] = []
    private var videoViewer: VideoViewer?
    private let quickMenu = NSMenu()
    private let appsPopover = NSPopover()
    private let awakeWindow = AwakeWindow()
    private var observations = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Installation.current.isNeeded {
            InstallerWindow.show { [weak self] in self?.takeOver() }
        } else {
            takeOver()
        }
    }

    private func takeOver() {
        Task {
            guard await OtherCopies.quit() else { NSApp.terminate(nil);return }
            start()
        }
    }

    private func start() {
        UserDefaults.standard.register(defaults: ["hover":true, "compact":true])
        controller = IslandController()
        AppUpdates.shared.start()
        makeMenu()
        setupHotKeys()
        #if NOTCHLY_PREVIEW
        previewChecks()
        #endif
        enter(reopen:false)
    }

    private func enter(reopen:Bool) {
        guard let controller else { InstallerWindow.bringForward();return }
        let hub = controller.hub
        switch AppEntrance.route(pending:!pendingFiles.isEmpty,reopen:reopen,notch:hub.options.behavior.showsIdleNotch,
                                 dock:hub.dock.options.enabled,menu:hub.options.menuBar.icon,shortcut:hub.shortcut) {
        case .panel: controller.expand(nil,for:8)
        case .settings: hub.openSettings()
        case .background: break
        case .files:
            let batch = pendingFiles
            pendingFiles.removeAll()
            application(NSApp,open:batch)
        }
    }

    #if NOTCHLY_PREVIEW
    /// Opt-in smoke test for the running Preview, without recording other
    /// windows. Only aggregate view and shortcut counts are printed to stdout.
    private func previewChecks() {
        guard DockStore.preview,CommandLine.arguments.contains("--preview-health") else { return }
        for delay in [3,12,52] {
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)) { [weak self] in
                guard let controller = self?.controller else { return }
                let hub = controller.hub
                let active = controller.dock.bars.values.filter { $0.shown && $0.panel.isVisible }
                let pets = active.filter { $0.mascot != .off && !$0.friendBox.isNull }
                let output:[String:Int] = [
                    "seconds":delay, "bars":active.count, "pets":pets.count,
                    "hamster":pets.filter { $0.mascot == .hamster }.count,
                    "widgets":hub.widgets.visible.count, "clock":hub.widgets.clocks.cadence,
                    "dockConflicts":hub.dock.shortcutsFailed.count, "studioConflicts":hub.refusedKeys.count,
                    "panelShortcut":hub.shortcut ? 1:0, "top":controller.panel.isVisible ? 1:0
                ]
                if var bytes = try? JSONSerialization.data(withJSONObject:output,options:.sortedKeys) {
                    bytes.append(10)
                    try? FileHandle.standardOutput.write(contentsOf:bytes)
                }
            }
        }
    }
    #endif

    private func setupHotKeys() {
        let hub = controller.hub
        // ⌃⌥O opens the panel.
        hub.shortcut = hotKeys.set(.panel, KeyCombo(31, 6144)) { [weak self] in self?.controller.toggleWithKeys() }
        let shots = hub.$options.map(\.shots).removeDuplicates { ($0.area, $0.screen, $0.words) == ($1.area, $1.screen, $1.words) }
        // While somebody chooses new keys in the settings, the old ones must not do anything.
        let resting = NotificationCenter.default.publisher(for: .init("NotchlyKeysRest")).map { $0.object as? Bool == true }.prepend(false).removeDuplicates()
        let commandAvailable = hub.inputSafety.$gate.map(\.open).removeDuplicates()
        commandAvailable.sink { [weak self] ready in
            if !ready { self?.commandTab.stop() }
        }.store(in:&observations)
        hub.dock.$options.map { value in
            var prefs = WindowPreferences(value.preferences)
            prefs.workspaces = value.enabled && prefs.workspaces
            return prefs
        }.removeDuplicates()
            .combineLatest(resting,commandAvailable).receive(on:DispatchQueue.main).sink { [weak self] prefs, rests, allowed in
                guard let self,allowed == controller.hub.inputSafety.gate.open else { return }
                controller.dock.switcher.settingsChanged()
                commandTab.stop()
                var conflicts = Set<String>()
                @MainActor func bind(_ name:HotKeys.Name,_ combo:KeyCombo,_ active:Bool,_ perform:@escaping (IslandController)->Void) {
                    if !hotKeys.set(name,rests || !active ? .none:combo,act:{ [weak self] in
                        if let controller = self?.controller { perform(controller) }
                    }) { conflicts.insert(combo.label) }
                }
                bind(.nextWindow,.init(48,2048),prefs.enabled && !prefs.command) { $0.dock.switcher.hotkey(direction:1,same:false) }
                bind(.backWindow,.init(48,2560),prefs.enabled && !prefs.command) { $0.dock.switcher.hotkey(direction:-1,same:false) }
                if prefs.enabled,prefs.command,!rests {
                    let using = allowed && commandTab.start(available:{ [weak self] in
                        guard let dock = self?.controller?.dock,!dock.capturing,!dock.resting else { return false }
                        return true
                    },disabled:{ [weak self] in self?.controller?.hub.inputSafety.send(.disabled) },advance:{ [weak self] direction in
                        self?.controller?.dock.switcher.hotkey(direction:direction,same:false)
                    })
                    // While the system keys are off, nobody else has taken them.
                    if allowed,!using { conflicts.insert("⌘ Tab") }
                }
                bind(.sameWindow,.init(KeyCombo.aboveTab,2048),prefs.enabled && prefs.same) { $0.dock.switcher.hotkey(direction:1,same:true) }
                bind(.priorWindow,.init(KeyCombo.aboveTab,2560),prefs.enabled && prefs.same) { $0.dock.switcher.hotkey(direction:-1,same:true) }
                bind(.nextSpace,.init(124,6144),prefs.workspaces) { $0.hub.dock.cycle(1) }
                bind(.priorSpace,.init(123,6144),prefs.workspaces) { $0.hub.dock.cycle(-1) }
                if !rests { hub.dock.shortcutsFailed = conflicts }
            }.store(in:&observations)
        let utilities = hub.dock.$options.map { value in
            [value.flag("paste.keys"),value.enabled && value.flag("terminal.keys") && value.profiles.contains { profile in
                profile.items.contains { $0.widget == .terminal }
            }]
        }.removeDuplicates()
        utilities.combineLatest(resting).receive(on:DispatchQueue.main).sink { [weak self] active, rests in
            guard let self else { return }
            var conflicts = Set<String>()
            for (i,entry) in [(HotKeys.Name.pasteBoard,KeyCombo(9,6144),DockWidget.clipboard),
                              (.terminal,KeyCombo(17,6144),.terminal)].enumerated() {
                if !hotKeys.set(entry.0,active[i] && !rests ? entry.1:.none,act:{ [weak self] in
                    self?.controller.dock.summon(entry.2)
                }) { conflicts.insert(entry.1.label) }
            }
            if !rests { hub.dock.utilityConflicts = conflicts }
        }.store(in:&observations)
        let extras = hub.studio.$options.map { $0.shortcutsEnabled ? $0.bindings:nil }.removeDuplicates()
        shots.combineLatest(extras,resting).receive(on: DispatchQueue.main).sink { [weak self] options, keys, rests in
            guard let self else { return }
            var refused = Set<HotKeys.Name>(),extra = Set<StudioCommand>()
            // Release the whole set before installing swaps, even during import.
            StudioCommand.allCases.forEach { self.hotKeys.remove($0.binding) }
            if rests { return }
            guard let keys else {
                hub.refusedKeys = [];hub.studio.refused = []
                refreshMenus()
                return
            }
            for command in StudioCommand.allCases {
                let combo:KeyCombo
                switch command {
                case .region:combo = options.area
                case .display:combo = options.screen
                case .recognition:combo = options.words
                default:combo = keys[command.rawValue] ?? .none
                }
                if !hotKeys.set(command.binding,combo,act:{ [weak self] in self?.controller.performStudio(command) }) {
                    refused.insert(command.binding)
                    extra.insert(command)
                }
            }
            hub.refusedKeys = refused
            hub.studio.refused = extra
            refreshMenus()
        }.store(in: &observations)
        hub.dock.$options.map(SpaceBindings.init).removeDuplicates()
            .combineLatest(resting).receive(on:DispatchQueue.main)
            .sink { [weak self] plan,rests in
                guard let self else { return }
                let active = rests ? []:plan.items.map { ($0.id,$0.key) }
                let refused = hotKeys.workspaces(active) { [weak self] id in
                    guard let store = self?.controller?.hub.dock,store.options.enabled else { return }
                    let display = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
                    store.switchTo(id,on:display?.dockKey)
                }
                if !rests { hub.dock.spaceConflicts = plan.duplicates.union(refused) }
            }.store(in:&observations)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        enter(reopen:true)
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let controller else { pendingFiles += urls; return }
        let center = controller.hub.studio
        var audio = [URL]()
        var videos = [URL]()
        for url in urls {
            if !url.isFileURL {
                if let route = StudioRoute(url,enabled:center.options.urls) { controller.acceptStudio(route) }
            } else if url.pathExtension.lowercased() == IconPack.suffix {
                let store = controller.hub.dock
                store.displaySettings(.dockWorkshop)
                store.icons.install(url,store:store,confirm:true)
            } else if VideoFormat.accepts(url),center.options.flag(VideoFormat.playbackKey,true) {
                videos.append(url)
            } else if let type = UTType(filenameExtension:url.pathExtension),type.conforms(to:.audio) {
                audio.append(url)
            } else { center.open(url) }
        }
        if !audio.isEmpty { controller.hub.player.openLocal(audio);controller.expand(.music,for:5) }
        if !videos.isEmpty {
            if videoViewer == nil {
                videoViewer = VideoViewer(screenBounds:StudioCenter.usableFrame) { [weak controller] url,time in
                    controller?.studioOperation.films?.open(url,at:time)
                }
                videoViewer?.closed = { [weak self] in self?.videoViewer = nil }
            }
            videoViewer?.open(videos)
        }
    }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        let studio = controller.hub.studio
        if studio.cloud.phase == .sending {
            let ask = NSAlert()
            ask.messageText = tr("Зупинити надсилання та вийти?","Cancel the upload and quit?","Прервать отправку и выйти?")
            ask.addButton(withTitle:tr("Продовжити надсилання","Continue upload","Продолжить отправку"))
            ask.addButton(withTitle:tr("Вийти","Quit","Выйти"))
            guard ask.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            studio.cloud.cancel()
        }
        let films = controller.studioOperation.films
        // Even without a Studio document, the shelf may still be adopting
        // a temporary ZIP. NSApplication must keep servicing main callbacks.
        Task { @MainActor in
            let saved = await films?.flush() ?? true
            while let job = studio.fileJobs.values.first { await job.value }
            let allowed = saved ? await studio.allowTermination():false
            if !allowed { films?.resume() }
            else {
                controller.bubble.shutdown()
                if controller.dock.needsWindowRestore { await controller.dock.restoreWindowsBeforeExit() }
                await BubbleWorkspace.finishHandoffs()
            }
            sender.reply(toApplicationShouldTerminate:allowed)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        videoViewer?.close()
        awakeWindow.close()
        controller?.hub.quick.stop()
        controller?.hub.inputSafety.stop()
        commandTab.stop()
        controller?.studioOperation.shutdown()
        controller?.hub.studio.shutdown()
        controller?.dock.shutdown()
        controller?.hub.tray.stop()
        hotKeys.stop()
    }

    private func makeMenu() {
        let hub = controller.hub
        menuBar = MenuBar(options: hub.options.menuBar) { [unowned self] button in
            button.toolTip = Self.tip
            button.target = self
            button.action = #selector(menuClick(_:))
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        }
        quickMenu.delegate = self
        refreshMenus()
        hub.quick.modeChanged = { [weak self] in self?.controller.quickModeChanged() }
        hub.quick.onMarkChange = { [weak self] active, fraction, detail in
            self?.menuBar.setAwakeMark(active:active,remainingFraction:fraction,detail:detail)
        }
        hub.quick.start(hub)
        // @Published emits before didSet persists the selected language.
        hub.$language.removeDuplicates().dropFirst().map { _ in }
            .merge(with: hub.studio.$options.map(\.commands).removeDuplicates().dropFirst().map { _ in })
            .merge(with: AppUpdates.shared.$available.removeDuplicates().dropFirst().map { _ in })
            .merge(with: hub.$options.map(\.tabs.visible).removeDuplicates().dropFirst().map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenus() }.store(in: &observations)
        hub.tray.bar = menuBar
        hub.tray.attach()
        hub.showAppPopup = { [weak self] in self?.presentApps(atNotch: true) }
        hub.showAwake = { [weak self] in self?.showControls() }
        for (name, holding) in [(NSPopover.willShowNotification, true), (NSPopover.didCloseNotification, false)] {
            NotificationCenter.default.publisher(for: name, object: appsPopover)
                .sink { _ in NotificationCenter.default.post(name: .init("NotchlyHold"), object: holding) }
                .store(in: &observations)
        }
        hub.tray.show = { [weak self] in self?.controller.expand(.monitor, for: 6) }
        hub.tray.showMusic = { [weak self] in self?.controller.expand(.music) }
        hub.$options.map(\.menuBar).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] options in
                guard let self else { return }
                let toggled = menuBar.hides != options.hidesIcons
                let microphoneChanged = menuBar.hideDuringMicrophone != (options.hidesIcons && options.hideDuringMicrophone)
                if microphoneChanged { hub.tray.resetDeviceCheck() }
                menuBar.apply(options)
                hub.monitor.inMenuBar = options.monitor
                // The scan asks the item, so the item changes first. A second subscription could come before this one.
                // Restyling the button must not restart an in-flight owner scan.
                if toggled || microphoneChanged { hub.tray.refresh() }
            }.store(in: &observations)
        hub.monitor.$load.sink { [weak self] in self?.menuBar.show($0) }.store(in: &observations)
        hub.tray.refresh()
    }

    private static var tip: String { tr("Notchly  ·  Правий клік для меню", "Notchly  ·  Right-click for menu") }

    @objc private func dockSettings() { controller.hub.dock.settings() }

    private func refreshMenus() {
        let quit = tr("Вийти з Notchly", "Quit Notchly")
        let bar = NSMenu()
        let appMenu = NSMenu(title: "Notchly")
        let editMenu = NSMenu(title: tr("Редагування", "Edit"))
        bar.addItem(withTitle: appMenu.title, action: nil, keyEquivalent: "").submenu = appMenu
        bar.addItem(withTitle: editMenu.title, action: nil, keyEquivalent: "").submenu = editMenu
        appMenu.addItem(withTitle: advancedTitle + "…", action: #selector(advanced), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: AppUpdates.shared.buttonTitle, action: #selector(checkForUpdates), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: tr("Закрити вікно", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for (title, action, key) in [
            (tr("Скасувати", "Undo"), "undo:", "z"),
            (tr("Повторити", "Redo"), "redo:", "Z"),
            (tr("Вирізати", "Cut"), "cut:", "x"),
            (tr("Скопіювати", "Copy"), "copy:", "c"),
            (tr("Вставити", "Paste"), "paste:", "v"),
            (tr("Вибрати все", "Select All"), "selectAll:", "a")
        ] {
            editMenu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
        quickMenu.removeAllItems()
        let controls = quickMenu.addItem(withTitle:tr("Швидкий доступ і сон…","Quick controls and sleep…","Быстрый доступ и сон…"),
                                         action:#selector(showControls),keyEquivalent:"")
        controls.image = NSImage(systemSymbolName:"cup.and.saucer.fill",accessibilityDescription:nil)
        controls.target = self
        quickMenu.addItem(.separator())
        for page in controller.hub.options.tabs.visible {
            let item = quickMenu.addItem(withTitle: page.title, action: #selector(show(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName:page.glyph,accessibilityDescription:nil)
            item.representedObject = page.rawValue
            item.target = self
        }
        quickMenu.addItem(.separator())
        let shot = quickMenu.addItem(withTitle: tr("Зняти область екрана", "Capture an area"), action: #selector(captureArea), keyEquivalent: "")
        shot.target = self
        shot.image = NSImage(systemSymbolName: SectionID.shots.glyph, accessibilityDescription: nil)
        if controller.hub.studio.options.shortcutsEnabled,let (key, flags) = controller.hub.options.shots.area.menuKey { (shot.keyEquivalent, shot.keyEquivalentModifierMask) = (key, flags) }
        let item = quickMenu.addItem(withTitle:tr("Студія","Studio","Студия"),action:nil,keyEquivalent:"")
        item.image = NSImage(systemSymbolName:"rectangle.stack.fill",accessibilityDescription:nil)
        let menu = NSMenu()
        let hub = controller.hub
        for group in [hub.studio.options.commands,[.recordArea,.recordScreen,.gif],[.history,.editPaste,.pinPaste,.clear]] {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for command in group {
                let entry = menu.addItem(withTitle:command.title,action:#selector(studioCommand(_:)),keyEquivalent:"")
                entry.representedObject = command.rawValue
                entry.target = self
                entry.image = NSImage(systemSymbolName:command.symbol,accessibilityDescription:nil)
                if hub.studio.options.shortcutsEnabled,!hub.studio.refused.contains(command),let (key,flags) = hub.combo(command).menuKey {
                    (entry.keyEquivalent,entry.keyEquivalentModifierMask) = (key,flags)
                }
            }
        }
        item.submenu = menu
        let apps = quickMenu.addItem(withTitle: tr("Приховані значки", "Hidden icons"), action: #selector(showApps), keyEquivalent: "")
        apps.target = self
        apps.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        let dockItem = quickMenu.addItem(withTitle:tr("Налаштувати Dock…","Configure Dock…"),action:#selector(dockSettings),keyEquivalent:"")
        dockItem.image = NSImage(systemSymbolName:"dock.rectangle",accessibilityDescription:nil)
        dockItem.target = self
        let settings = quickMenu.addItem(withTitle: advancedTitle + "…", action: #selector(advanced), keyEquivalent: ",")
        settings.target = self
        settings.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        let update = quickMenu.addItem(withTitle: AppUpdates.shared.buttonTitle, action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        update.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        quickMenu.addItem(withTitle: quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func checkForUpdates() {
        controller.collapse()
        AppUpdates.shared.check()
    }

    @objc private func advanced() {
        awakeWindow.close()
        controller.hub.openSettings()
    }
    @objc private func studioCommand(_ item:NSMenuItem) {
        if let name = item.representedObject as? String,let action = StudioCommand(rawValue:name) {
            controller.performStudio(action,leaving:true)
        }
    }
    @objc private func captureArea() { controller.capture(.area) }

    @objc private func showApps() { presentApps(atNotch: false) }

    // A remotely hosted status button can receive clicks without a local
    // window. Use the notch for the apps popover and the nested actions menu.
    private func menuAnchor(atNotch: Bool = false, drawer: Bool = false) -> (NSView, NSRect) {
        if !atNotch, let button = menuBar.item?.button, button.window != nil {
            controller.collapse()
            return (button, drawer && menuBar.hides ? menuBar.drawerRect : button.bounds)
        }
        let host = controller.surface
        let height = controller.hub.cameraHeight
        return (host, NSRect(x: host.bounds.midX - 2, y: host.bounds.maxY - height, width: 4, height: height))
    }

    private func presentApps(atNotch: Bool) {
        if appsPopover.isShown { appsPopover.performClose(nil); return }
        awakeWindow.close()
        let hub = controller.hub
        let view = MenuBarPopup(tray: hub.tray, hub: hub) { [weak self] in self?.appsPopover.performClose(nil) }
        appsPopover.behavior = .transient
        appsPopover.animates = hub.options.behavior.animations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        appsPopover.contentViewController = NSHostingController(rootView: view)
        let (anchor, rect) = menuAnchor(atNotch: atNotch, drawer: true)
        appsPopover.show(relativeTo: rect, of: anchor, preferredEdge: .minY)
    }

    @objc private func showControls() { openControls(click: nil) }

    private func openControls(click: CGPoint?) {
        // Let the actions menu finish tracking before the panel takes the keyboard.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if awakeWindow.isShown { awakeWindow.close(); return }
            if appsPopover.isShown { appsPopover.performClose(nil) }
            controller.collapse()
            awakeWindow.show(hub: controller.hub, menuBar: menuBar, click: click) { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let (anchor, rect) = menuAnchor()
                    quickMenu.popUp(positioning:nil,at:rect.origin,in:anchor)
                }
            }
        }
    }

    @objc private func menuClick(_ sender: NSStatusBarButton) {
        let target = NSApp.currentEvent.flatMap({ menuBar.target(at:$0.locationInWindow) }) ?? .panel
        if target == .panel, NSApp.currentEvent?.type == .rightMouseUp, !NSEvent.modifierFlags.contains(.control) {
            openControls(click: NSEvent.mouseLocation)
        } else if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
            menuBar.item?.menu = quickMenu
            sender.performClick(nil)
        } else if target == .panel && NSEvent.modifierFlags.contains(.option) {
            controller.hub.quick.toggleAwake()
        } else {
            switch target {
            case .drawer: showApps()
            case .monitor: controller.toggle(.monitor)
            case .panel: controller.toggle()
            case let target: menuBar.openPinned(target)
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) { menuBar.item?.menu = nil }
    @objc private func show(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let page = SectionID(rawValue: raw),
              controller.hub.options.tabs.visible.contains(page) else { return }
        controller.expand(page, for: 6)
    }
}

@main
struct NotchlyApp {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == AgentHook.flag {
            AgentHook.run(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "--widget" {
            exit(WidgetInbox.run(Array(CommandLine.arguments.dropFirst(2))))
        }
        if CommandLine.arguments.dropFirst().first == SystemDock.flag { SystemDock.restoreOnly(); return }
        // Only words of a picture are wanted, no app.
        if CommandLine.arguments.dropFirst().first == StudioVision.flag { StudioVision.run() }
        if CommandLine.arguments.dropFirst().first == TextReader.flag { TextReader.run() }
        let app = NSApplication.shared
        let delegate = NotchlyDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
