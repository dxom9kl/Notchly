import SwiftUI
import AppKit

/// Seven rows at two points per pixel in the compact notch. Only the dot
/// breathes, so the silhouette stays easy to recognize at a glance.
struct PixelQuestion: View {
    let agent: Agent
    var moves = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        let pulse = moves && !reduceMotion
        ZStack {
            Glyph(dot: false).fill(AgentPixels.color(agent).gradient)
            Glyph(dot: true).fill(AgentPixels.color(agent))
                .brightness(pulse && bright ? 0.32 : 0.08)
                .opacity(pulse && !bright ? 0.67 : 1)
                .animation(pulse ? .easeInOut(duration: 0.9).repeatCount(5, autoreverses: true) : nil, value: bright)
        }
        .onAppear { bright = pulse }
        .onChange(of: pulse) { _, enabled in bright = enabled }
    }

    private struct Glyph: Shape {
        let dot: Bool
        func path(in rect: CGRect) -> Path {
            let cells = dot ? [0, 0, 0, 0, 0, 0, 4] : [14, 17, 1, 2, 4, 0, 0]
            let step = min(rect.height / 7, rect.width / 5)
            let side = step * 0.91
            var shape = Path()
            for (row, mask) in cells.enumerated() {
                for col in 0..<5 where mask & (16 >> col) != 0 {
                    let cell = CGRect(x: rect.midX + CGFloat(col - 2) * step - side / 2,
                                      y: rect.midY + CGFloat(row - 3) * step - side / 2, width: side, height: side)
                    shape.addRoundedRect(in: cell, cornerSize: .init(width: side * 0.18, height: side * 0.18))
                }
            }
            return shape
        }
    }
}

/// Cells at the same radius share a layer. Core Animation runs the wave without
/// invoking SwiftUI, a timer or a display link on each frame.
struct AgentPixels: NSViewRepresentable {
    let agent: Agent
    var moves: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func color(_ agent: Agent) -> Color {
        agent == .codex ? Color(red: 79/255, green: 116/255, blue: 1) : Color(red: 246/255, green: 93/255, blue: 46/255)
    }

    func makeNSView(context: Context) -> Matrix { Matrix() }
    func updateNSView(_ view: Matrix, context: Context) {
        view.update(agent: agent, moving: moves && !reduceMotion)
    }

    final class Matrix: NSView {
        private var rings: [(radiusSquared: Int, shape: CAShapeLayer)] = []
        private var agent: Agent?
        private var moving = false
        private var drawnSize = CGSize.zero
        private var animating = false

        init() {
            super.init(frame: .zero)
            layer = CALayer()
            wantsLayer = true
            for (radius, opacity) in [(0, 1.0), (1, 0.98), (2, 0.74), (4, 0.63), (5, 0.30), (8, 0.08)] {
                let shape = CAShapeLayer()
                shape.opacity = Float(opacity)
                layer?.addSublayer(shape)
                rings.append((radius, shape))
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            guard bounds.size != drawnSize else { return }
            drawnSize = bounds.size
            let cell = min(bounds.width, bounds.height) / 5.4
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (radius, shape) in rings {
                let path = CGMutablePath()
                for x in -2...2 {
                    for y in -2...2 where x*x + y*y == radius {
                        let rect = CGRect(x: bounds.midX + cell * (CGFloat(x) * 1.1 - 0.5),
                                          y: bounds.midY + cell * (CGFloat(y) * 1.1 - 0.5), width: cell, height: cell)
                        path.addRoundedRect(in: rect, cornerWidth: cell * 0.18, cornerHeight: cell * 0.18)
                    }
                }
                shape.frame = bounds
                shape.contentsScale = window?.backingScaleFactor ?? 2
                shape.path = path
            }
            CATransaction.commit()
        }

        func update(agent: Agent, moving: Bool) {
            if agent != self.agent {
                self.agent = agent
                let color = NSColor(AgentPixels.color(agent)).cgColor
                for (_, shape) in rings { shape.fillColor = color }
            }
            self.moving = moving
            animate()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            drawnSize = .zero
            needsLayout = true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                center.addObserver(self, selector: #selector(visibilityChanged),
                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            animate(force: true)
        }

        @objc private func visibilityChanged() { animate() }

        private func animate(force: Bool = false) {
            let enabled = moving && window?.occlusionState.contains(.visible) == true
            guard force || enabled != animating else { return }
            animating = enabled
            let start = CACurrentMediaTime() - 1.5
            for (radius, shape) in rings {
                guard enabled else { shape.removeAnimation(forKey: "pulse"); continue }
                let wave = CAKeyframeAnimation(keyPath: "opacity")
                let low = radius < 2 ? 0.38 : radius < 5 ? 0.24 : 0.12
                wave.values = [low, 1, 0.58, low, low]
                wave.keyTimes = [0, 0.21, 0.38, 0.61, 1]
                wave.timingFunctions = [.easeInEaseOut, .easeIn, .easeOut, .linear].map(CAMediaTimingFunction.init(name:))
                wave.duration = 1.48
                wave.beginTime = shape.convertTime(start, from: nil) + sqrt(Double(radius)) * 0.17
                wave.repeatCount = .infinity
                shape.add(wave, forKey: "pulse")
            }
        }
    }
}
