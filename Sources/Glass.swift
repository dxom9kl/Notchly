import AppKit
import SwiftUI

extension View {
    /// Liquid Glass of macOS 26. Older versions get a dark surface.
    /// It has no tint: macOS draws tinted glass much darker in the window in front than in all others.
    @ViewBuilder func liquidGlass(in shape: some Shape, clear: Bool = false) -> some View {
        if #available(macOS 26, *) {
            glassEffect(clear ? .clear : .regular, in: shape)
        } else {
            background(Color(white: 0.11).opacity(0.94), in: shape)
        }
    }

    /// The surface of a card or a button: a little lighter than black, a piece of glass on glass.
    func tile(in shape: some Shape = .rect(cornerRadius: 14)) -> some View { modifier(Tile(shape: shape)) }

    /// White text over clear glass needs a shadow, because anything can be behind it.
    @ViewBuilder func legible(on glass: Bool) -> some View {
        if glass { shadow(color: .black.opacity(0.42), radius: 1.2).shadow(color: .black.opacity(0.36), radius: 5, y: 1) } else { self }
    }

    /// Pieces of glass inside flow into each other when they come close.
    @ViewBuilder func meltingGlass(_ distance: CGFloat) -> some View {
        if #available(macOS 26, *) { GlassEffectContainer(spacing: distance) { self } } else { self }
    }
}

extension Image {
    /// Fills its frame and is cut at the edges. SwiftUI cuts only what people see: the rest of a long picture would still take the mouse from everything beside it.
    func filling() -> some View {
        Color.clear.overlay { resizable().scaledToFill().allowsHitTesting(false) }.clipped().contentShape(Rectangle())
    }
}

/// What cards are made of. It depends on what the panel hangs over.
enum TileLook: EnvironmentKey {
    case black, clear, shaded
    static let defaultValue = Self.black

    /// Small text on a card has to be readable over a white window too.
    fileprivate var shade: Double { self == .shaded ? 0.38 : 0.16 }
}

extension EnvironmentValues {
    var tileLook: TileLook {
        get { self[TileLook.self] }
        set { self[TileLook.self] = newValue }
    }
}

private struct Tile<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.tileLook) private var look

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                shape.fill(.black.opacity(look.shade))
                shape.fill(.white.opacity(0.08))
                if look != .black { GlassRim(shape: shape, strength: 0.42, line: 1) }
            }
        }
    }
}

/// A panel whose glass always looks alive. macOS flattens the glass of every window that is not in front,
/// and a click that makes a panel key would change its look.
class GlassPanel: NSPanel {
    // AppKit asks this while it draws, but doesn't mention it in its headers. If a newer macOS stops asking, the glass is only flatter.
    @objc(hasKeyAppearance) func looksActive() -> Bool { true }
    /// Events over an empty part of a window go to the app behind it. With this much black it isn't empty, and nobody can see it.
    static let trace = 0.005
}

/// Where windows are. macOS tells that without any permission, but not what is in them.
enum WindowsBehind {
    static func cover(_ area: CGRect, below window: Int) -> Bool {
        cover(area, CGWindowListCopyWindowInfo([.optionOnScreenBelowWindow, .excludeDesktopElements], CGWindowID(max(0, window))) as? [[String: Any]] ?? [])
    }

    /// Whether ordinary windows are behind a good part of the area.
    static func cover(_ area: CGRect, _ windows: [[String: Any]]) -> Bool {
        windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowAlpha as String] as? Double ?? 1 > 0.3,
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return false }
            let shared = bounds.intersection(area)
            return shared.width * shared.height > area.width * area.height * 0.2
        }
    }
}

enum LiquidGlass {
    static let available: Bool = { if #available(macOS 26, *) { true } else { false } }()
}

/// Light along the edge of glass: bright where it comes from, a reflection on the other side.
struct GlassRim<S: Shape>: View {
    let shape: S
    var strength = 1.0
    var line: CGFloat = 1

    var body: some View {
        shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0.62 * strength), location: 0), .init(color: .white.opacity(0.10 * strength), location: 0.42),
                                            .init(color: .white.opacity(0.07 * strength), location: 0.62), .init(color: .white.opacity(0.34 * strength), location: 1)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: line)
            .allowsHitTesting(false)
    }
}

/// Light taps of a Force Touch trackpad. Other Macs stay silent.
/// Only for what happens without a click: a click is felt by itself, and a tap after it feels like a second one.
@MainActor
enum Haptics {
    enum Tap { case light, firm }
    static var enabled = true

    static func tap(_ tap: Tap = .light) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(tap == .light ? .alignment : .levelChange, performanceTime: .now)
    }
}

extension PanelOptions.Appearance {
    var isGlass: Bool { glass && LiquidGlass.available }
}
