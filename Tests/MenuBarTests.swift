import AppKit

@main
struct MenuBarTests {
    @MainActor static func main() async {
        findsPlaces()
        repairsPlaces()
        choosesShortcuts()
        nativeSelection()
        detectsClientButtons()
        groupsStatusHelpers()
        recoversMissingAndRestartedHelpers()
        await changingSelection()
        hitsOnlyShortcuts()
        modelsDrawer()
        checksMicrophoneVisibility()
        knowsSystemItems()
        opensTheRightThing()
        drawsTiles()
        print("PASS — menu bar visibility, owner selection, shortcuts, hit testing and system icons")
    }

    // An isolated stand-in. No test changes the real menu bar or activates a system filter.
    final class Driver: MenuVisibilityDriver {
        var requests: [[String]] = []
        var replies: [MenuVisibilityAPI.Reply] = []
        var issued: [NSObject] = []
        var ended: [NSObject] = []
        func configuration(for identifiers: [String]) -> NSObject? { requests.append(identifiers); return NSObject() }
        func makeToken() -> NSObject? {
            let token = NSObject()
            issued.append(token)
            return token
        }
        func start(_ token: NSObject, configuration: NSObject, reply: @escaping MenuVisibilityAPI.Reply) {
            replies.append(reply)
        }
        func end(_ token: NSObject) {
            precondition(!ended.contains(token))
            ended.append(token)
        }
    }

    @MainActor static func changingSelection() async {
        func flush() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        let driver = Driver()
        let filter = MenuVisibility(api: driver)
        let one = MenuVisibilitySelection.Policy(excluded: ["A"], allowed: ["B", "C"])
        let two = MenuVisibilitySelection.Policy(excluded: ["A", "B"], allowed: ["C"])
        let last = MenuVisibilitySelection.Policy(excluded: ["B"], allowed: ["A", "C"])
        for choice in [one, two, one, two, last, last] { filter.apply(choice) }
        precondition(filter.state == .applying && driver.requests == [one.allowed] && driver.ended.isEmpty)
        driver.replies[0](nil)
        await flush()
        precondition(driver.requests == [one.allowed, last.allowed] && driver.ended.isEmpty)
        driver.replies[1](nil)
        await flush()
        filter.apply(last)
        precondition(filter.state == .active && driver.ended == [driver.issued[0]] && driver.requests.count == 2)
        filter.apply(two)
        filter.restore(.missingIndicator)
        driver.replies[2](nil)
        await flush()
        precondition(filter.state == .missingIndicator && driver.ended.count == 3)
        filter.apply(last)
        filter.apply(one)
        driver.replies[3](NSError(domain: "test", code: 1))
        await flush()
        precondition(filter.state == .applying && driver.requests.last == one.allowed)
        driver.replies[4](NSError(domain: "test", code: 2))
        await flush()
        precondition(filter.state == .refused && driver.ended.count == 5)
        filter.apply(one)
        filter.apply(nil)
        driver.replies[5](nil)
        await flush()
        precondition(filter.state == .idle && driver.issued.count == driver.ended.count)
    }

    static func recoversMissingAndRestartedHelpers() {
        typealias Client = MenuStatusOwners.Client
        let domain = "NotchlyMenuHelpers.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let chat = Client(pid: 101, identifier: "com.openai.codex", owner: "com.openai.codex")
        let spot = Client(pid: 102, identifier: "com.openai.sky.app", owner: chat.owner)
        let agent = Client(pid: 103, identifier: "at.obdev.littlesnitch.agent", owner: "at.obdev.littlesnitch")
        let other = Client(pid: 104, identifier: "org.other.client", owner: "org.other")
        let unrelated = Client(pid: 105, identifier: spot.identifier, owner: "org.unrelated")
        let live = [chat, spot, agent, other, unrelated]
        var remembered = MenuStatusOwners.Registry(defaults)
        precondition(remembered.recover(live: live, reported: [], hidden: []) == [spot, agent])
        precondition(remembered.recover(live: live, reported: [spot.pid, agent.pid], hidden: []) == [])
        var selection = MenuVisibilitySelection(defaults)
        let owners: Set<String> = [chat.owner, agent.owner, other.owner]
        selection.mark(owners, hidden: true)
        remembered.remember([chat.owner: [chat.identifier, spot.identifier], other.owner: [other.identifier],
                             "org.example": ["org.example.unselected"]], hidden: owners)
        let afterWake = MenuStatusOwners.Registry(defaults)
        precondition(afterWake.saved == [chat.owner: [spot.identifier], other.owner: [other.identifier]])
        let restart = Client(pid: 401, identifier: other.identifier, owner: other.owner)
        let snapshot = [chat, spot, agent, restart, unrelated]
        let recovered = afterWake.recover(live: snapshot, reported: [], hidden: selection.hidden)
        precondition(recovered == [chat, spot, agent, restart])
        let running = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.pid, $0.identifier) })
        var index = MenuStatusOwners.Index()
        index.update(recovered, running: running, hidden: owners)
        precondition(index.groups.count == 3 && index.groups[chat.owner] == [chat, spot])
        precondition(index.groups[agent.owner] == [agent])
        let policy = selection.policy(running: Set(running.values), inventory: owners, aliases: index.aliases)
        precondition(policy?.excluded == [chat.identifier, spot.identifier, agent.identifier, other.identifier])
        let reveal = selection.policy(running: Set(running.values), inventory: owners, aliases: index.aliases, revealing: agent.owner)
        precondition(reveal?.allowed.contains(agent.identifier) == true && reveal?.excluded.contains(spot.identifier) == true)
        selection.reset()
        var restored = MenuVisibilitySelection(defaults)
        precondition(restored.hidden.isEmpty && restored.previous == owners)
        restored.undo()
        precondition(MenuVisibilitySelection(defaults).hidden == owners && restored.previous == nil)
        index.update([], running: running, hidden: [], keepVisible: true)
        precondition(index.groups.count == 3)
        index.update([], running: [chat.pid: "com.other"], hidden: owners, keepVisible: true)
        precondition(index.groups.isEmpty)
        remembered.remember([:], hidden: [])
        precondition(MenuStatusOwners.Registry(defaults).saved.isEmpty)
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
        let protected = ["ua.obriy.notch", "ua.obriy.notch.preview2", "com.apple.controlcenter", "com.apple.SystemUIServer"]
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
        let cold = saved.policy(running:owners,inventory:owners)!
        precondition(cold.allowed.contains("ua.obriy.notch") && cold.allowed.contains("ua.obriy.notch.preview2"))
        precondition(MenuStatusOwners.Client.resolve(pid:77,identifier:"ua.obriy.notch.preview2",path:"/Test/Notchly Preview.app") == nil)
        let clicked = "org.example.tray9"
        selection.setRule(.call,for:clicked)
        selection.setRule(.battery,for:"org.example.tray1")
        selection.setRule(.display,for:"org.example.tray2")
        selection.setRule(.foreground,for:"org.example.tray4")
        selection.setRule(.call,for:"ua.obriy.notch")
        let conditional = MenuVisibilitySelection(defaults)
        let exceptions = conditional.exceptions(active:"org.example.tray4",onBattery:true,external:false,call:true)
        precondition(exceptions == [clicked,"org.example.tray1","org.example.tray4"])
        let during = conditional.policy(running:active,inventory:owners,exceptions:exceptions)!
        precondition(during.excluded == policy.excluded.subtracting(exceptions))
        precondition(conditional.policy(running:active,inventory:owners) == policy)
        precondition(conditional.exceptions(active:nil,onBattery:false,external:true,call:false) == ["org.example.tray2"])
        precondition(conditional.rules.count == 4)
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
        for width in [23.0, 32.0] {
            for count in 1...3 {
                let face = MenuBarLayout(leftCount: 0, rightCount: 0, drawer: true, icon: true, columns: count, columnWidth: width)
                precondition(face.width == 45 + width * CGFloat(count))
                precondition(face.hit(11) == .drawer && face.hit(35) == .panel)
                precondition(face.hit(45) == .monitor && face.hit(face.width - 0.1) == .monitor && face.hit(face.width) == nil)
            }
        }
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

    static func checksMicrophoneVisibility() {
        let call = MenuBarLayout(leftCount: 0, rightCount: 0, drawer: true, icon: false, columns: 0, microphone: true)
        precondition(call.width == 32 && call.drawerX == 10 && call.hit(5) == .drawer && call.hit(27) == .drawer)
        for width in [23.0, 32.0] {
            let normal = MenuBarLayout(leftCount: 1, rightCount: 2, drawer: true, icon: true, columns: 3, columnWidth: width)
            var active = normal
            active.microphone = true
            precondition(active.width == normal.width + 10 && active.hit(10) == .left(0))
            precondition(active.width - active.drawerX == normal.width - normal.drawerX)
            precondition(active.hit(active.microphoneX) == .drawer && active.hit(active.drawerX) == .drawer)
            precondition(active.hit(active.markX) == .panel && active.hit(active.monitorX) == .monitor)
            precondition(active.hit(active.rightX) == .right(0))
        }
        let bar = CGRect(x: 800, y: 0, width: 600, height: 32)
        let frame = CGRect(x: 1200, y: 0, width: 60, height: 32)
        let test = MenuMicrophone.Position(bars: [bar], button: frame, width: 44, center: 11)
        precondition(test.visible(frames: [frame]) { $0 == CGPoint(x: 1219, y: 16) })
        precondition(!test.visible(frames: [frame]) { _ in false }) // Stale AX frame in overflow.
        precondition(!test.visible(frames: []) { _ in true })
        precondition(!test.visible(frames: [frame.offsetBy(dx: -415, dy: 0)]) { _ in true })
        precondition(!test.visible(frames: [frame.offsetBy(dx: 170, dy: 0)]) { _ in true }) // Only the dot fits.
        precondition(!test.visible(frames: [frame.offsetBy(dx: 0, dy: -10)]) { _ in true })
        precondition(!test.visible(frames: [frame.insetBy(dx: 10, dy: 0)]) { _ in true })
        let compact = MenuMicrophone.Position(bars: [bar], button: frame, width: call.width,
                                              center: call.microphoneX + MenuBarLayout.microphoneWidth / 2)
        precondition(compact.visible(frames: [frame]) { $0 == CGPoint(x: 1219, y: 16) })
        let overflow = MenuMicrophone.Position(bars: [], button: frame, width: call.width, center: 5)
        precondition(!overflow.visible(frames: [frame]) { _ in true })
        let second = bar.offsetBy(dx: -2100, dy: -250)
        let screens = MenuMicrophone.Position(bars: [bar, second], button: frame, width: 44, center: 11)
        let both = [frame, frame.offsetBy(dx: -2100, dy: -250)]
        precondition(!screens.visible(frames: [frame]) { _ in true })
        precondition(!screens.visible(frames: both) { $0.x > 0 })
        precondition(screens.visible(frames: both) { _ in true })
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
