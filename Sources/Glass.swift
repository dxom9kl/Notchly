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

    /// Pieces of glass inside flow into each other when they come close.
    @ViewBuilder func meltingGlass(_ distance: CGFloat) -> some View {
        if #available(macOS 26, *) { GlassEffectContainer(spacing: distance) { self } } else { self }
    }
}

/// A panel whose glass always looks alive. macOS flattens the glass of every window that is not in front,
/// and a click that makes a panel key would change its look.
class GlassPanel: NSPanel {
    // AppKit asks this while it draws, but doesn't mention it in its headers. If a newer macOS stops asking, the glass is only flatter.
    @objc(hasKeyAppearance) func looksActive() -> Bool { true }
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
