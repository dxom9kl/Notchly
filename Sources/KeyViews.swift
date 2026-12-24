import SwiftUI

private struct KeySpots: PreferenceKey {
    static let defaultValue: [KeySpot] = []
    static func reduce(value: inout [KeySpot], nextValue: () -> [KeySpot]) { value += nextValue() }
}

private struct KeysActive: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var keysActive: Bool {
        get { self[KeysActive.self] }
        set { self[KeysActive.self] = newValue }
    }
}

private struct KeyPageName: EnvironmentKey { static let defaultValue = "" }
private extension EnvironmentValues {
    var keyPageName: String {
        get { self[KeyPageName.self] }
        set { self[KeyPageName.self] = newValue }
    }
}

private struct KeySpotReader: ViewModifier {
    let make: (CGRect) -> KeySpot
    @Environment(\.keysActive) private var active
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content.background {
            if active, enabled {
                GeometryReader { place in Color.clear.preference(key: KeySpots.self, value: [make(place.frame(in: .named("page")))]) }
            }
        }
    }
}

extension View {
    /// Lets the arrow keys come here and Return do the same as a click.
    func keySpot(_ id: String, first: Bool = false, round: CGFloat = 10, turn: ((Int) -> Void)? = nil, mark: (() -> Void)? = nil,
                 drop: (() -> Void)? = nil, act: @escaping () -> Void) -> some View {
        modifier(KeySpotReader { KeySpot(id: id, frame: $0, first: first, round: round, act: act, turn: turn, mark: mark, drop: drop) })
    }

    /// A page with controls for the keys, and the ring around the one that they are on.
    func keyPage(_ keys: KeyPilot, page: SectionID, still: Bool) -> some View {
        coordinateSpace(name: "page")
            .onPreferenceChange(KeySpots.self) { [weak keys] spots in keys?.see(spots, on: page.rawValue) }
            .overlay(alignment: .topLeading) { KeyRing(keys: keys, page: page.rawValue, still: still) }
            .modifier(KeysScope(keys: keys, page: page.rawValue))
    }
}

private struct KeysScope: ViewModifier {
    @ObservedObject var keys: KeyPilot
    let page: String
    func body(content: Content) -> some View { content.environment(\.keysActive, keys.active).environment(\.keyPageName, page) }
}

private struct KeyRing: View {
    @ObservedObject var keys: KeyPilot
    let page: String
    let still: Bool

    var body: some View {
        if let spot = keys.spot, keys.page == page {
            let frame = spot.frame.insetBy(dx: -3, dy: -3)
            RoundedRectangle(cornerRadius: min(spot.round + 3, frame.height / 2)).fill(.white.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: min(spot.round + 3, frame.height / 2)).strokeBorder(obLilac, lineWidth: 2))
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                .animation(still ? nil : .spring(response: 0.26, dampingFraction: 0.82), value: spot.id)
                .transition(.opacity).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// A list that follows the keys. It knows its order, because things out of sight have no place yet.
struct KeyScroll<Content: View>: View {
    @ObservedObject var keys: KeyPilot
    let grid: KeyGrid
    var axis = Axis.Set.vertical
    /// Something new here is always worth a look.
    var top: String?
    @ViewBuilder let content: Content
    @Environment(\.keyPageName) private var page

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(axis, showsIndicators: axis == .vertical) { content }
                .onChange(of: keys.wanted) { _, id in
                    if let id, grid.ids.contains(id) { withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo(id) } }
                }
                .onChange(of: top) { _, top in if let top { reader.scrollTo(top, anchor: axis == .horizontal ? .leading : .top) } }
        }
        .onAppear { keys.see(grid, on: page) }
        .onChange(of: grid) { _, grid in keys.see(grid, on: page) }
    }
}
