import Foundation

/// Rebuild the Carbon registrations only when an assigned key or its owner
/// changes. Layout, theme and icon edits don't touch a live shortcut.
struct SpaceBindings:Equatable {
    struct Item:Equatable {
        let id:UUID
        let key:KeyCombo
    }
    var items = [Item]()
    var duplicates = Set<UUID>()
    init(_ options:DockOptions) {
        guard options.enabled else { return }
        for profile in options.profiles {
            let key = options.spaceShortcut(profile.id)
            guard key.recordable else { continue }
            if items.contains(where:{ $0.key == key }) { duplicates.insert(profile.id) }
            else { items.append(Item(id:profile.id,key:key)) }
        }
    }
}

extension DockOptions {
    func spaceShortcut(_ id:UUID) -> KeyCombo {
        guard let raw = preferences["space.key."+id.uuidString],raw.utf8.count <= 100,
              let result = try? JSONDecoder().decode(KeyCombo.self,from:Data(raw.utf8)),
              result.recordable else { return .none }
        return result
    }
    mutating func setSpaceShortcut(_ key:KeyCombo,for id:UUID) -> Bool {
        guard profiles.contains(where:{ $0.id == id }) else { return false }
        let name = "space.key."+id.uuidString
        guard key.isSet else { preferences[name] = nil;return true }
        guard key.recordable,!profiles.contains(where:{ $0.id != id && spaceShortcut($0.id) == key }),
              let bytes = try? JSONEncoder().encode(key) else { return false }
        preferences[name] = String(decoding:bytes,as:UTF8.self)
        return true
    }
}
