import SwiftUI

extension Image {
    /// Fills its frame and is cut at the edges. SwiftUI cuts only what people see: the rest of a long picture would still take the mouse from everything beside it.
    func filling() -> some View {
        Color.clear.overlay { resizable().scaledToFill().allowsHitTesting(false) }.clipped().contentShape(Rectangle())
    }
}
