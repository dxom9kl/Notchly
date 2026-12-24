import AppKit
import SwiftUI
import Combine

@MainActor
final class NotchlyDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var controller: IslandController!
    private lazy var hotKeys = HotKeys()
    private var menuBar: MenuBar!
    private var pendingAudio: [URL] = []
    private let quickMenu = NSMenu()
    private let appsPopover = NSPopover()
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
            await OtherCopies.quit()
            start()
        }
    }

    private func start() {
        UserDefaults.standard.register(defaults: ["hover":true, "compact":true])
        controller = IslandController()
        AppUpdates.shared.start()
        makeMenu()
        setupHotKeys()
        if pendingAudio.isEmpty {
            controller.expand(nil, for: 8)
        } else {
            controller.hub.player.openLocal(pendingAudio)
            pendingAudio.removeAll()
            controller.expand(.music,for:5)
        }
    }

    private func setupHotKeys() {
        let hub = controller.hub
        // ⌃⌥O opens the panel.
        hub.shortcut = hotKeys.set(.panel, KeyCombo(31, 6144)) { [weak self] in self?.controller.toggleWithKeys() }
        let shots = hub.$options.map(\.shots).removeDuplicates { ($0.area, $0.screen, $0.words) == ($1.area, $1.screen, $1.words) }
        // While somebody chooses new keys in the settings, the old ones must not do anything.
        let resting = NotificationCenter.default.publisher(for: .init("NotchlyKeysRest")).map { $0.object as? Bool == true }.prepend(false).removeDuplicates()
        hub.dock.$options.map { WindowPreferences($0.preferences) }.removeDuplicates()
            .combineLatest(resting).receive(on:DispatchQueue.main).sink { [weak self] prefs, rests in
                guard let self else { return }
                controller.dock.switcher.end(immediate:true)
                var conflicts = Set<String>()
                @MainActor func bind(_ name:HotKeys.Name,_ combo:KeyCombo,_ active:Bool,_ perform:@escaping (IslandController)->Void) {
                    if !hotKeys.set(name,rests || !active ? .none:combo,act:{ [weak self] in
                        if let controller = self?.controller { perform(controller) }
                    }) { conflicts.insert(combo.label) }
                }
                let held = prefs.command ? 256:2048
                bind(.nextWindow,.init(48,held),prefs.enabled) { $0.dock.switcher.hotkey(direction:1,same:false) }
                bind(.backWindow,.init(48,held+512),prefs.enabled) { $0.dock.switcher.hotkey(direction:-1,same:false) }
                bind(.sameWindow,.init(50,2048),prefs.enabled && prefs.same) { $0.dock.switcher.hotkey(direction:1,same:true) }
                bind(.priorWindow,.init(50,2560),prefs.enabled && prefs.same) { $0.dock.switcher.hotkey(direction:-1,same:true) }
                bind(.nextSpace,.init(124,6144),prefs.workspaces) { $0.hub.dock.options.cycle() }
                bind(.priorSpace,.init(123,6144),prefs.workspaces) { $0.hub.dock.options.cycle(by:-1) }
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
        shots.combineLatest(resting).receive(on: DispatchQueue.main).sink { [weak self] options, rests in
            guard let self else { return }
            var refused = Set<HotKeys.Name>()
            for (name, combo, start) in [(HotKeys.Name.area, options.area, CaptureKind.area), (.screen, options.screen, .screen), (.words, options.words, .words)] {
                if !hotKeys.set(name, rests ? .none : combo, act: { [weak self] in self?.controller.capture(start) }) { refused.insert(name) }
            }
            if !rests { hub.refusedKeys = refused }
            refreshMenus()
        }.store(in: &observations)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let controller { controller.expand(nil,for:8) } else { InstallerWindow.bringForward() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let controller else { pendingAudio += urls; return }
        controller.hub.player.openLocal(urls)
        controller.expand(.music,for:5)
    }

    func applicationWillTerminate(_ notification: Notification) {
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
        // @Published emits before didSet persists the selected language.
        hub.$language.removeDuplicates().dropFirst().map { _ in }
            .merge(with: AppUpdates.shared.$available.removeDuplicates().dropFirst().map { _ in })
            .merge(with: hub.$options.map(\.tabs.visible).removeDuplicates().dropFirst().map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenus() }.store(in: &observations)
        hub.tray.bar = menuBar
        hub.tray.attach()
        hub.showAppPopup = { [weak self] in self?.presentApps(atNotch: true) }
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
        menuBar.item?.button?.toolTip = Self.tip
        quickMenu.removeAllItems()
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
        if let (key, flags) = controller.hub.options.shots.area.menuKey { (shot.keyEquivalent, shot.keyEquivalentModifierMask) = (key, flags) }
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

    @objc private func advanced() { controller.hub.openSettings() }
    @objc private func captureArea() { controller.capture(.area) }

    @objc private func showApps() { presentApps(atNotch: false) }

    private func presentApps(atNotch: Bool) {
        if appsPopover.isShown { appsPopover.performClose(nil); return }
        let hub = controller.hub
        let view = MenuBarPopup(tray: hub.tray, hub: hub) { [weak self] in self?.appsPopover.performClose(nil) }
        appsPopover.behavior = .transient
        appsPopover.animates = hub.options.behavior.animations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        appsPopover.contentViewController = NSHostingController(rootView: view)
        if !atNotch, let button = menuBar.item?.button, button.window != nil {
            controller.collapse()
            appsPopover.show(relativeTo: menuBar.hides ? menuBar.drawerRect : button.bounds, of: button, preferredEdge: .minY)
        } else {
            let host = controller.surface
            let rect = NSRect(x: host.bounds.midX - 2, y: host.bounds.maxY - hub.cameraHeight, width: 4, height: hub.cameraHeight)
            appsPopover.show(relativeTo: rect, of: host, preferredEdge: .minY)
        }
    }

    @objc private func menuClick(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
            menuBar.item?.menu = quickMenu
            sender.performClick(nil)
        } else {
            switch NSApp.currentEvent.flatMap({ menuBar.target(at: $0.locationInWindow) }) ?? .panel {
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
