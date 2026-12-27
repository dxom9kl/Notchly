import SwiftUI

/// Use the same unmodified artwork as the menu bar. Only the outer ring
/// changes with a session, so switching modes never swaps the portrait.
struct AwakeEmblem: View {
    let active: Bool
    let fraction: Double?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var progress: CGFloat {
        guard active else { return 0 }
        guard let fraction, fraction.isFinite else { return 1 }
        return min(1, max(0, fraction))
    }

    var body: some View {
        let dark = scheme == .dark
        let ice = dark ? Color(red: 0.56, green: 0.82, blue: 1) : Color(red: 0.15, green: 0.44, blue: 0.72)
        let light = dark ? Color.white : Color(red: 0.57, green: 0.77, blue: 0.95)
        ZStack {
            NotchlyMark(side: 46)
            Circle().strokeBorder(.primary.opacity(dark ? 0.18 : 0.13), lineWidth: 1.5)
            Circle().inset(by: 0.75).trim(from: 0, to: progress)
                .stroke(LinearGradient(colors: [light, ice], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(progress > 0 ? 1 : 0)
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: progress)
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }
}
