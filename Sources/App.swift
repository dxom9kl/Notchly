import AppKit
import Carbon.HIToolbox
import Combine

@MainActor
final class NotchlyDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var controller: IslandController!
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var menuBar: MenuBar!
    private var pendingAudio: [URL] = []
    private let quickMenu = NSMenu()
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
        let success = setupHotKey()
        controller.hub.shortcut = success
        if pendingAudio.isEmpty {
            controller.expand(nil, for: 8)
        } else {
            controller.hub.player.openLocal(pendingAudio)
            pendingAudio.removeAll()
            controller.expand(.music,for:5)
        }
    }

    private func setupHotKey() -> Bool {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let success = GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,
                                            MemoryLayout<EventHotKeyID>.size,nil,&key)
            guard success == noErr, key.signature == 0x4F425259, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<NotchlyDelegate>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { delegate.controller.toggleWithKeys() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let key = EventHotKeyID(signature:0x4F425259,id:1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_O), UInt32(controlKey | optionKey), key,
                                   GetApplicationEventTarget(), 0, &hotKey) == noErr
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
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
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
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenus() }.store(in: &observations)
        hub.tray.bar = menuBar
        hub.tray.show = { [weak self] in self?.controller.expand(.monitor, for: 6) }
        hub.tray.showMusic = { [weak self] in self?.controller.expand(.music) }
        hub.$options.map(\.menuBar).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] options in
                self?.menuBar.apply(options)
                hub.monitor.inMenuBar = options.monitor
                hub.tray.refresh()
            }.store(in: &observations)
        hub.monitor.$load.sink { [weak self] in self?.menuBar.show($0) }.store(in: &observations)
    }

    private static var tip: String { tr("Notchly  ·  Правий клік для меню", "Notchly  ·  Right-click for menu") }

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
        for (id,page) in SectionID.allCases.enumerated() {
            let item = quickMenu.addItem(withTitle: page.title, action: #selector(show(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName:page.glyph,accessibilityDescription:nil)
            item.tag = id
            item.target = self
        }
        quickMenu.addItem(.separator())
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

    @objc private func menuClick(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
            menuBar.item?.menu = quickMenu
            sender.performClick(nil)
        } else if let event = NSApp.currentEvent, menuBar.openPinned(at: event.locationInWindow) {
            return
        } else if let event = NSApp.currentEvent, menuBar.isMonitor(at: event.locationInWindow) {
            controller.toggle(.monitor)
        } else { controller.toggle() }
    }

    func menuDidClose(_ menu: NSMenu) { menuBar.item?.menu = nil }
    @objc private func show(_ sender: NSMenuItem) {
        controller.expand(SectionID.allCases[sender.tag], for: 6)
    }
}

@main
struct NotchlyApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = NotchlyDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
