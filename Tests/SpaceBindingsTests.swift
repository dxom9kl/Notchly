import Foundation
@main
struct SpaceBindingsTests {
    static func main() throws {
        var options = DockOptions()
        let first = options.selected
        let a = KeyCombo(1,6144)
        let b = KeyCombo(9,2304)
        precondition(options.setSpaceShortcut(a,for:first))
        options.duplicate()
        let second = options.selected
        precondition(!options.spaceShortcut(second).isSet)
        precondition(!options.setSpaceShortcut(a,for:second))
        precondition(!options.setSpaceShortcut(.init(1,0),for:second))
        precondition(!options.setSpaceShortcut(.init(1,512),for:second))
        precondition(options.setSpaceShortcut(b,for:second))
        precondition(SpaceBindings(options).items.isEmpty)
        options.enabled = true
        let before = SpaceBindings(options)
        precondition(before.items == [.init(id:first,key:a),.init(id:second,key:b)])
        options.active.theme = .railway
        options.active.name = "Name"
        options.cycle()
        precondition(before == SpaceBindings(options))
        let data = try JSONEncoder().encode(options)
        precondition(SpaceBindings(DockOptions.decode(data)!) == before)
        options.preferences["space.key."+second.uuidString] = options.preferences["space.key."+first.uuidString]
        precondition(SpaceBindings(options).items.count == 1 && SpaceBindings(options).duplicates == [second])
        options.remove(first)
        precondition(SpaceBindings(options).items == [.init(id:second,key:a)])
        precondition(options.setSpaceShortcut(.none,for:second) && SpaceBindings(options).items.isEmpty)
        print("SpaceBindingsTests passed. No live shortcuts registered. Switching, collisions, removal, malformed values and disabling covered")
    }
}
