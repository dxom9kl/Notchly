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

    mutating func update(hides: Bool, numbers: Bool) {
        if hides {
            // The user can have moved icons around the hamster, so a good order stays.
            guard !inOrder else { return }
            if line == nil { before = hamster }
            // The clock and Control Center are always the last ones. Everything else is on the left of these two.
            hamster = 0
            line = 1
        } else {
            if line != nil { hamster = before ?? hamster ?? 0 }
            line = nil
            before = nil
            // An item without a place goes to the far left, where the camera can cover it.
            if numbers { hamster = hamster ?? 0 }
        }
    }
}
