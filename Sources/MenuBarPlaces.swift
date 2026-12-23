import Foundation

/// Where Notchly's two items stand, counted from the right end of the menu bar.
struct MenuBarPlaces: Equatable {
    var hamster: Double?
    /// The empty item. Everything on its left hides.
    var line: Double?
    /// Where the hamster was before the icons were hidden.
    var before: Double?

    /// The hamster has to be on the right of the line, otherwise it hides together with the others.
    var inOrder: Bool {
        guard let hamster, let line else { return false }
        return hamster < line
    }

    /// Preserve the original position even when repairing a misplaced divider.
    mutating func restoreDivider() {
        if line == nil { before = before ?? hamster }
        hamster = 0
        line = 1
    }

    mutating func update(hides: Bool, numbers: Bool) {
        if hides {
            // The user can have moved icons around the hamster, so a good order stays.
            guard !inOrder else { return }
            // The clock and Control Center are always the last ones. Everything else is on the left of these two.
            restoreDivider()
        } else {
            if line != nil { hamster = before ?? hamster ?? 0 }
            line = nil
            before = nil
            // An item without a place goes to the far left, where the camera can cover it.
            if numbers { hamster = hamster ?? 0 }
        }
    }
}

/// Only an app's identity and the item's identifier are saved. Titles can contain
/// changing or personal information, and process IDs change on every launch.
struct MenuBarPins {
    private static let preference = "panel.menuBar.pins"
    private static let rightPreference = "panel.menuBar.rightPins"
    enum Place: String, CaseIterable { case left, popup, right }
    private let defaults: UserDefaults
    private(set) var left: [String]
    private(set) var right: [String]
    var keys: Set<String> { Set(left + right) }

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // The previous version stored just the left side.
        var seen = Set<String>()
        left = (defaults.stringArray(forKey: Self.preference) ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
        right = (defaults.stringArray(forKey: Self.rightPreference) ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func key(owner: String, identifier: String?, index: Int) -> String {
        if let identifier, !identifier.isEmpty { return "\(owner)|id:\(identifier)" }
        return "\(owner)|slot:\(index)"
    }

    mutating func toggle(_ key: String) {
        move(key, to: place(key) == .popup ? .left : .popup)
    }

    func place(_ key: String) -> Place {
        left.contains(key) ? .left : right.contains(key) ? .right : .popup
    }

    mutating func move(_ key: String, to place: Place) {
        guard !key.isEmpty, self.place(key) != place else { return }
        left.removeAll { $0 == key }
        right.removeAll { $0 == key }
        if place == .left { left.append(key) }
        if place == .right { right.append(key) }
        save()
    }

    mutating func shift(_ key: String, by delta: Int) {
        if let i = left.firstIndex(of: key), left.indices.contains(i + delta) {
            left.swapAt(i, i + delta)
        } else if let i = right.firstIndex(of: key), right.indices.contains(i + delta) {
            right.swapAt(i, i + delta)
        } else { return }
        save()
    }

    private func save() {
        defaults.set(left, forKey: Self.preference)
        defaults.set(right, forKey: Self.rightPreference)
    }

    mutating func reset() {
        left.removeAll()
        right.removeAll()
        defaults.removeObject(forKey: Self.preference)
        defaults.removeObject(forKey: Self.rightPreference)
    }

    /// A second process for an app must not duplicate its pin.
    func selected<T>(from hidden: [T], key: KeyPath<T, String>) -> [T] {
        let items = Dictionary(hidden.map { ($0[keyPath: key], $0) }, uniquingKeysWith: { first, _ in first })
        return (left + right).compactMap { items[$0] }
    }

    static let pitch: CGFloat = 24

    static func index(at x: CGFloat, count: Int) -> Int? {
        guard x >= 0, x < CGFloat(count) * pitch else { return nil }
        return Int(x / pitch)
    }
}

/// All click targets and the rendered image use the same coordinates, in points.
struct MenuBarLayout {
    enum Target: Equatable { case left(Int), right(Int), drawer, panel, monitor }
    let leftCount: Int, rightCount: Int
    let drawer: Bool, icon: Bool
    let columns: Int
    static let column: CGFloat = 32, button: CGFloat = 22, mark: CGFloat = 19
    var columnWidth: CGFloat = MenuBarLayout.column
    var microphone = false
    static let microphoneWidth: CGFloat = 10
    // Keep the arrow, hamster and readings anchored when the badge appears.
    // The badge and the arrow both open the drawer.
    var microphoneX: CGFloat { CGFloat(leftCount) * MenuBarPins.pitch }
    var drawerX: CGFloat { microphoneX + (microphone && drawer ? Self.microphoneWidth : 0) }
    var markX: CGFloat { drawerX + (drawer ? Self.button : 0) }
    var monitorX: CGFloat { markX + (icon ? Self.mark + (columns > 0 ? 4 : 0) : 0) }
    var rightX: CGFloat { monitorX + CGFloat(columns) * columnWidth }
    var width: CGFloat { rightX + CGFloat(rightCount) * MenuBarPins.pitch }

    func hit(_ x: CGFloat) -> Target? {
        guard x >= 0 && x < width else { return nil }
        if let i = MenuBarPins.index(at: x, count: leftCount) { return .left(i) }
        if x < markX { return .drawer }
        if x < monitorX { return .panel }
        if x < rightX { return .monitor }
        return MenuBarPins.index(at: x - rightX, count: rightCount).map(Target.right)
    }

    /// Leave room for both sides when the menu bar is crowded. The rest stay in the popup.
    static func fit(left: Int, right: Int, capacity: Int) -> (left: Int, right: Int) {
        let maxSlots = max(0, capacity)
        let r = min(right, max(maxSlots / 2, maxSlots - left))
        return (min(left, maxSlots - r), r)
    }
}
