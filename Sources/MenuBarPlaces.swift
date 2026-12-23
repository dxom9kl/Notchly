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
    private let defaults: UserDefaults
    private(set) var keys: Set<String>

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        keys = Set(defaults.stringArray(forKey: Self.preference) ?? [])
    }

    static func key(owner: String, identifier: String?, index: Int) -> String {
        if let identifier, !identifier.isEmpty { return "\(owner)|id:\(identifier)" }
        return "\(owner)|slot:\(index)"
    }

    mutating func toggle(_ key: String) {
        if !keys.insert(key).inserted { keys.remove(key) }
        defaults.set(keys.sorted(), forKey: Self.preference)
    }

    mutating func reset() {
        keys.removeAll()
        defaults.removeObject(forKey: Self.preference)
    }

    /// Use the order of the real icons. Never add a shortcut for a visible
    /// original or twice for the same app running in multiple processes.
    func selected<T>(from hidden: [T], key: KeyPath<T, String>) -> [T] {
        var remaining = keys
        return hidden.filter { remaining.remove($0[keyPath: key]) != nil }
    }

    static let pitch: CGFloat = 24

    static func index(at x: CGFloat, count: Int) -> Int? {
        guard x >= 0, x < CGFloat(count) * pitch else { return nil }
        return Int(x / pitch)
    }
}
