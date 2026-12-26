import AppKit
import SwiftUI

extension MediaOptions.Wave {
    var title: String {
        switch self {
        case .aurora: tr("Сяйво", "Aurora")
        case .ribbon: tr("Стрічка", "Ribbon")
        case .dots: tr("Крапки", "Dots")
        }
    }

    var colors: [NSColor] {
        let hex: [Int] = switch self {
        case .aurora: [0x60EAFF, 0xA69AFF, 0xFF99CA]
        case .ribbon: [0x79F4DC, 0x7AD5FF, 0xB199FF]
        case .dots: [0xFFA766, 0xFF859C, 0xF0A5FF]
        }
        return hex.map { NSColor(srgbRed: CGFloat($0 >> 16) / 255, green: CGFloat($0 >> 8 & 255) / 255,
                                  blue: CGFloat($0 & 255) / 255, alpha: 1) }
    }

    // The keyframes are in a fixed 24 × 18 coordinate system. Reuse them
    // across windows and pause/resume; each layer still owns its timing.
    @MainActor private static var frames: [WaveKey: [CGPath]] = [:]
    private struct WaveKey: Hashable {
        let style: MediaOptions.Wave
        let echo: Bool
    }
    @MainActor func keyframes(secondary: Bool) -> [CGPath] {
        let key = WaveKey(style:self, echo:secondary && self == .ribbon)
        if let cached = Self.frames[key] { return cached }
        let paths = (0...48).map { path(turn:Double($0)/48, secondary:key.echo) }
        Self.frames[key] = paths
        return paths
    }

    /// Precompute a periodic path. Each frame has the same number of path elements,
    /// so the compositor can interpolate smoothly at the display's refresh rate.
    func path(turn: Double, secondary: Bool = false) -> CGPath {
        let shape = CGMutablePath(), t = turn * .pi * 2
        switch self {
        case .aurora:
            for i in 0..<7 {
                let f = Double(i), center = sin(.pi * (f + 0.7) / 7.4)
                let pulse = 0.53 + 0.29 * cos(t * 3 - f * 1.08) + 0.18 * sin(t * 5 + f * 1.8)
                let h = 3 + (3 + 11 * center) * pulse
                let rect = CGRect(x: 0.3 + f * 3.5, y: 9 - h / 2, width: 2.4, height: h)
                shape.addRoundedRect(in: rect, cornerWidth: 1.2, cornerHeight: 1.2)
            }
        case .ribbon:
            for i in 0...36 {
                let f = Double(i) / 36, u = f * .pi
                let envelope = sin(u) * (secondary ? 4.2 : 6.3) + 0.8
                let phase = secondary ? t * -2 + .pi * 0.65 : t * 2
                let y = 9 + envelope * (0.72 * sin(u * 3.5 - phase) + 0.28 * cos(u * 5.5 + t))
                let p = CGPoint(x: 1.2 + f * 21.6, y: y)
                if i == 0 { shape.move(to: p) } else { shape.addLine(to: p) }
            }
        case .dots:
            for i in 0..<7 {
                let f = Double(i)
                let wave = sin(2 * t + f * 1.02)
                let y = 9 + wave * (2 + 3.7 * sin(.pi * f / 6))
                let r = 1.32 + 0.28 * cos(3 * t - 0.72 * f)
                shape.addEllipse(in: CGRect(x: 1.65 + 3.45 * f - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
        return shape
    }
}

/// An indicator of playback, independent of the microphone or system audio samples.
struct SoundWave: NSViewRepresentable {
    let moves: Bool
    var style: MediaOptions.Wave = .aurora
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeNSView(context: Context) -> WaveView { WaveView() }
    func updateNSView(_ view: WaveView, context: Context) { view.set(style, moving: moves && !reduced) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WaveView, context: Context) -> CGSize? { WaveView.size }

    final class WaveView: NSView {
        static let size = CGSize(width: 24, height: 18)
        private let gradient = CAGradientLayer()
        private let mask = CALayer()
        private let main = CAShapeLayer()
        private let echo = CAShapeLayer()
        private var style: MediaOptions.Wave?
        private var moving = false
        private var running = false

        init() {
            super.init(frame: .init(origin: .zero, size: Self.size))
            wantsLayer = true
            layer = CALayer()
            gradient.frame = bounds
            gradient.startPoint = .init(x: 0, y: 0.5)
            gradient.endPoint = .init(x: 1, y: 0.5)
            mask.frame = bounds
            gradient.mask = mask
            layer?.addSublayer(gradient)
            for shape in [echo, main] {
                shape.frame = mask.bounds
                shape.lineCap = .round
                shape.lineJoin = .round
                shape.contentsScale = 2
                mask.addSublayer(shape)
            }
            echo.opacity = 0.48
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(visibility), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            render(force: true)
        }

        @objc private func visibility() { render() }

        func set(_ next: MediaOptions.Wave, moving: Bool) {
            let changed = next != style
            guard changed || moving != self.moving else { return }
            self.moving = moving
            style = next
            render(force: changed)
        }

        private func render(force: Bool = false) {
            guard let style else { return }
            let animate = moving && window?.occlusionState.contains(.visible) == true
            guard force || animate != running else { return }
            running = animate
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            gradient.colors = style.colors.map(\.cgColor)
            let now = CACurrentMediaTime()
            for shape in [main, echo] {
                let secondary = shape === echo
                shape.removeAnimation(forKey: "wave")
                shape.isHidden = secondary && style != .ribbon
                guard !shape.isHidden else { continue }
                shape.fillColor = style == .ribbon ? nil : NSColor.white.cgColor
                shape.strokeColor = style == .ribbon ? NSColor.white.cgColor : nil
                shape.lineWidth = secondary ? 1.4 : 2.15
                shape.path = style.path(turn: 0.14, secondary: secondary)
                guard animate else { continue }
                let animation = CAKeyframeAnimation(keyPath: "path")
                animation.values = style.keyframes(secondary: secondary)
                animation.duration = style == .aurora ? 2.16 : 2.8
                animation.beginTime = shape.convertTime(now, from: nil)
                animation.calculationMode = .linear
                animation.repeatCount = .infinity
                shape.add(animation, forKey: "wave")
            }
        }
    }
}
