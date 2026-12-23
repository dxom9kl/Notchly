import AppKit

@main
struct MenuBarTests {
    static func main() {
        findsPlaces()
        repairsPlaces()
        choosesShortcuts()
        nativeSelection()
        detectsClientButtons()
        groupsStatusHelpers()
        hitsOnlyShortcuts()
        modelsDrawer()
        knowsSystemItems()
        opensTheRightThing()
        drawsTiles()
        print("PASS — menu bar visibility, owner selection, shortcuts, hit testing and system icons")
    }

    static func groupsStatusHelpers() {
        typealias Client = MenuStatusOwners.Client
        let host = Client(pid: 11, identifier: "org.app", owner: "org.app")
        let helper = Client(pid: 22, identifier: "org.app.status", owner: host.owner)
        let overflow = Client(pid: 33, identifier: "org.extra", owner: "org.extra")
        let launched = Client(pid: 44, identifier: "org.new", owner: "org.new")
        var running: [pid_t: String] = [11: host.identifier, 22: helper.identifier, 33: overflow.identifier]
        var index = MenuStatusOwners.Index()
        var sweep = MenuStatusOwners.Sweep(running: running)
        index.update([helper, host, helper], running: running, hidden: [])
        precondition(index.groups.count == 1 && index.groups[host.owner] == [host, helper])
        precondition(sweep.additions(in: index) == [host.owner])
        var selection = MenuVisibilitySelection(nil)
        selection.mark([helper.identifier], hidden: true)
        selection.groupHelpers(index.aliases)
        precondition(selection.hidden == [host.owner])
        running[launched.pid] = launched.identifier
        index.update([overflow, launched], running: running, hidden: selection.hidden)
        precondition(index.groups.count == 3 && index.groups[host.owner] == [host, helper])
        let open = Set(running.values)
        let keys = Set(index.groups.keys)
        let hidden = selection.policy(running: open, inventory: keys, aliases: index.aliases)
        precondition(hidden?.excluded == [host.identifier, helper.identifier])
        precondition(selection.policy(running: open, inventory: keys, aliases: index.aliases, revealing: host.owner) == nil)
        // An immediate user choice takes priority over an in-progress Hide all.
        sweep.keep.insert(host.owner)
        precondition(sweep.additions(in: index) == [overflow.owner])
        running[host.pid] = "org.different"
        index.update([], running: running, hidden: selection.hidden)
        precondition(index.groups == [host.owner: [helper]])
        let helperOnly = selection.policy(running: Set(running.values), inventory: Set(index.groups.keys), aliases: index.aliases)
        precondition(helperOnly?.excluded == [helper.identifier])
        running[helper.pid] = nil
        index.update([], running: running, hidden: selection.hidden)
        precondition(index.groups.isEmpty)
    }

    static func detectsClientButtons() {
        // Two displays, a missing node, a system button, Apple's overflow
        // control and two extras from the same owner. Only two apps qualify.
        struct Node {
            let pid: pid_t
            let role: String
            let children: [Int]
            init(_ pid: pid_t, _ role: String, _ children: [Int] = []) {
                self.pid = pid
                self.role = role
                self.children = children
            }
        }
        let tree: [Int: Node] = [
            0: Node(1, kAXWindowRole, [1, 3, 4, 7, 8, 9, 99]),
            1: Node(1, kAXGroupRole, [2]),
            2: Node(10, kAXButtonRole),
            3: Node(1, kAXButtonRole),
            4: Node(1, kAXGroupRole, [5]),
            5: Node(1, kAXGroupRole, [6]),
            6: Node(20, kAXMenuButtonRole),
            7: Node(1, kAXGroupRole, [11]),
            8: Node(1, kAXGroupRole, [12]),
            9: Node(1, kAXMenuRole, [13]),
            11: Node(10, kAXButtonRole),
            12: Node(30, kAXMenuBarItemRole),
            13: Node(40, kAXButtonRole)
        ]
        let result = MenuStatusOwners.find(in: [0, 0], host: 1, candidates: [10, 20, 40],
            pid: { tree[$0]?.pid }, role: { tree[$0]?.role }, children: { tree[$0]?.children ?? [] })
        precondition(result.map(\.pid) == [10, 20] && result.map(\.button) == [2, 6])
    }

    static func nativeSelection() {
        let suite = "MenuOwnerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let owners = Set((1...12).map { "org.example.tray\($0)" })
        let protected = ["ua.obriy.notch", "com.apple.controlcenter", "com.apple.SystemUIServer"]
        let active = owners.union(protected).union(["org.example.new"])
        let stay: Set<String> = ["org.example.tray3", "org.example.tray10"]
        var selection = MenuVisibilitySelection(defaults)
        precondition(selection.policy(running: active, inventory: owners) == nil)
        selection.mark(active.subtracting(["org.example.new"]).union([""]), hidden: true)
        precondition(selection.hidden == owners)
        selection.mark(stay, hidden: false)
        let saved = MenuVisibilitySelection(defaults)
        let policy = saved.policy(running: active, inventory: owners)!
        precondition(policy.excluded.count == 10 && policy.excluded == owners.subtracting(stay))
        precondition(Set(policy.allowed) == active.subtracting(policy.excluded))
        precondition(policy.allowed.contains("org.example.new"))
        let clicked = "org.example.tray9"
        let temporary = saved.policy(running: active, inventory: owners, revealing: clicked)!
        precondition(temporary.excluded.count == 9 && temporary.allowed.contains(clicked))
        precondition(saved.policy(running: active, inventory: owners) == policy)
        precondition(saved.policy(running: active, inventory: stay) == nil)
        precondition(saved.policy(running: stay, inventory: owners) == nil)
        precondition(saved.policy(running: active, inventory: [clicked], revealing: clicked) == nil)
        selection.reset()
        precondition(MenuVisibilitySelection(defaults).hidden.isEmpty)
        // An in-memory preview must not write the live set.
        var preview = MenuVisibilitySelection(nil)
        preview.mark(owners, hidden: true)
        precondition(MenuVisibilitySelection(nil).hidden.isEmpty)
    }

    static func updated(_ places: MenuBarPlaces, hides: Bool, numbers: Bool) -> MenuBarPlaces {
        var places = places
        places.update(hides: hides, numbers: numbers)
        return places
    }

    static func findsPlaces() {
        // macOS chooses the place of a lonely hamster. The numbers need one that the camera can't cover.
        precondition(updated(.init(), hides: false, numbers: false) == .init())
        precondition(updated(.init(), hides: false, numbers: true) == .init(hamster: 0))
        precondition(updated(.init(hamster: 412), hides: false, numbers: true) == .init(hamster: 412))

        // Hiding remembers the user's own place and gives it back. Without one the hamster stays in sight.
        let hidden = updated(.init(hamster: 412), hides: true, numbers: true)
        precondition(hidden == .init(hamster: 0, line: 1, before: 412) && hidden.inOrder)
        precondition(updated(hidden, hides: true, numbers: false) == hidden)
        precondition(updated(hidden, hides: false, numbers: false) == .init(hamster: 412))
        precondition(updated(updated(.init(), hides: true, numbers: true), hides: false, numbers: false) == .init(hamster: 0))
    }

    static func repairsPlaces() {
        // The user can drag icons across the line. Only a hamster on the wrong side has to return.
        let dragged = MenuBarPlaces(hamster: 286, line: 324)
        precondition(updated(dragged, hides: true, numbers: true) == dragged)
        precondition(updated(.init(hamster: 340, line: 324, before: 412), hides: true, numbers: true) == .init(hamster: 0, line: 1, before: 412))
        // A place can be missing.
        precondition(updated(.init(line: 1), hides: true, numbers: true) == .init(hamster: 0, line: 1))
        precondition(!MenuBarPlaces(line: 1).inOrder && !MenuBarPlaces(hamster: 0).inOrder && !MenuBarPlaces(hamster: 1, line: 1).inOrder)
        var misplaced = MenuBarPlaces(hamster: 57, line: 5, before: 412)
        misplaced.restoreDivider()
        precondition(misplaced.inOrder)
        precondition(updated(misplaced, hides: false, numbers: false) == .init(hamster: 412))
    }

    static func choosesShortcuts() {
        let domain = "MenuBarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let wifi = MenuBarPins.key(owner: "com.apple.controlcenter", identifier: "wifi", index: 2)
        let first = MenuBarPins.key(owner: "com.example.app", identifier: nil, index: 0)
        let second = MenuBarPins.key(owner: "com.example.app", identifier: nil, index: 1)
        precondition(wifi == MenuBarPins.key(owner: "com.apple.controlcenter", identifier: "wifi", index: 5))
        precondition(wifi != MenuBarPins.key(owner: "com.example.app", identifier: "wifi", index: 2))
        precondition(first != second)

        var pins = MenuBarPins(defaults)
        precondition(pins.keys.isEmpty)
        pins.toggle(wifi)
        pins.toggle(first)
        // An original dragged out of the hidden group never gets a duplicate.
        let saved = MenuBarPins(defaults)
        precondition(saved.selected(from: [first, first, second], key: \.self) == [first])
        // Pinned shortcuts now follow the user's order, even if AX enumerates them differently.
        precondition(saved.selected(from: [first, second, wifi], key: \.self) == [wifi, first])
        pins.toggle(first)
        precondition(MenuBarPins(defaults).keys == [wifi])
        pins.move(first, to: .right)
        pins.move(second, to: .right)
        pins.shift(second, by: -1)
        pins.shift(second, by: -1)
        precondition(pins.right == [second, first] && pins.left == [wifi])
        pins.move(second, to: .left)
        let reloaded = MenuBarPins(defaults)
        precondition(reloaded.selected(from: [first, second, wifi, first], key: \.self) == [wifi, second, first])
        precondition(reloaded.place(first) == .right && reloaded.place(second) == .left)
        pins.move(second, to: .popup)
        precondition(MenuBarPins(defaults).place(second) == .popup)
        pins.reset()
        precondition(MenuBarPins(defaults).keys.isEmpty)
    }

    static func modelsDrawer() {
        let bar = MenuBarLayout(leftCount: 1, rightCount: 2, drawer: true, icon: true, columns: 3)
        precondition(bar.hit(-1) == nil && bar.hit(2) == .left(0))
        precondition(bar.hit(bar.drawerX) == .drawer && bar.hit(bar.markX) == .panel)
        precondition(bar.hit(bar.monitorX) == .monitor && bar.hit(bar.rightX) == .right(0))
        precondition(bar.hit(bar.width - 0.1) == .right(1) && bar.hit(bar.width) == nil)
        let alone = MenuBarLayout(leftCount: 0, rightCount: 0, drawer: true, icon: false, columns: 0)
        precondition(alone.width == MenuBarLayout.button && alone.hit(2) == .drawer)
        for left in 0...10 { for right in 0...10 { for capacity in 0...10 {
            let size = MenuBarLayout.fit(left: left, right: right, capacity: capacity)
            precondition(size.left <= left && size.right <= right && size.left + size.right == min(capacity,left+right))
            if min(left,right) > 0 && capacity > 1 { precondition(min(size.left,size.right) > 0) }
        }}}
    }

    static func hitsOnlyShortcuts() {
        let width = MenuBarPins.pitch
        precondition(MenuBarPins.index(at: 0, count: 0) == nil)
        precondition(MenuBarPins.index(at: -0.1, count: 2) == nil)
        precondition(MenuBarPins.index(at: 0, count: 2) == 0)
        precondition(MenuBarPins.index(at: width - 0.1, count: 2) == 0)
        precondition(MenuBarPins.index(at: width, count: 2) == 1)
        precondition(MenuBarPins.index(at: 2 * width, count: 2) == nil)
    }

    static func knowsSystemItems() {
        let control = "com.apple.controlcenter"
        for (item, kind) in [("wifi", SystemIcon.wifi), ("bluetooth", .bluetooth), ("sound", .sound), ("battery", .battery), ("focusmode", .focus),
                             ("now-playing", .nowPlaying), ("screen-mirroring", .mirroring), ("stage-manager", .stageManager), ("airdrop", .airdrop),
                             ("keyboard-brightness", .keyboardLight), ("display", .display), ("something-new", .other)] {
            precondition(SystemIcon(owner: control, identifier: "com.apple.menuextra.\(item)", label: nil) == kind)
        }
        precondition(SystemIcon(owner: "com.apple.systemuiserver", identifier: nil, label: "Siri") == .siri)
        precondition(SystemIcon(owner: "com.apple.systemuiserver", identifier: nil, label: "Time Machine") == .timeMachine)
        precondition(SystemIcon(owner: "com.apple.TextInputMenuAgent", identifier: nil, label: "Ukrainian") == .inputSource)
        precondition(SystemIcon(owner: "com.apple.Spotlight", identifier: nil, label: "Search") == .spotlight)
        // Other apps, also Apple's own ones, keep their icons.
        for owner in ["com.example.wifi", "com.apple.iCal", nil] { precondition(SystemIcon(owner: owner, identifier: nil, label: "Wi-Fi") == nil) }
    }

    static func opensTheRightThing() {
        let app = "/Applications/Example.app"
        precondition(IconTarget(owner: app) == .app(app))
        // A helper leads to the app around it.
        precondition(IconTarget(owner: app + "/Contents/Library/LoginItems/Example Helper.app") == .app(app))
        precondition(SystemIcon.nowPlaying.target == .music && SystemIcon.spotlight.target == .search)

        // Every page and every app is really there on this macOS.
        let pages = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions"), includingPropertiesForKeys: nil)) ?? []
        let known = Set(pages.compactMap { Bundle(url: $0)?.bundleIdentifier })
        for icon in SystemIcon.allCases {
            if case .settings(let page) = icon.target { precondition(known.contains(page), "\(icon): \(page)") }
            if case .app(let path) = icon.target { precondition(FileManager.default.fileExists(atPath: path), "\(icon): \(path)") }
        }
    }

    static func drawsTiles() {
        for kind in SystemIcon.allCases {
            // The same number of points on every display.
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                          isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            kind.tile().draw(in: NSRect(x: 0, y: 0, width: 96, height: 96))
            NSGraphicsContext.current = nil
            var glyph = 0, color = 0
            for x in 0..<bitmap.pixelsWide { for y in 0..<bitmap.pixelsHigh {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.alphaComponent > 0.9 else { continue }
                if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) > 0.95 { glyph += 1 } else { color += 1 }
            } }
            precondition(glyph > 60 && color > 3000, "\(kind): \(glyph) white and \(color) colored points")
        }
    }
}
