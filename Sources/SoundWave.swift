import AppKit
import SwiftUI

/// The wave beside the camera while music plays: the system's "waveform" symbol, whose bars light up one after another.
/// Core Animation runs it outside the app. The animated symbol itself kept a tenth of a processor core busy all the time.
struct SoundWave: NSViewRepresentable {
    let moves: Bool

    func makeNSView(context: Context) -> Bars { Bars() }
    func updateNSView(_ bars: Bars, context: Context) { bars.moves = moves }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Bars, context: Context) -> CGSize? { Bars.size }

    final class Bars: NSView {
        static let size = CGSize(width: 14, height: 16)
        private static let heights: [CGFloat] = [4, 10, 15.5, 8, 12.5, 5]
        private let bars = heights.map { _ in CALayer() }
        var moves = false {
            didSet { if moves != oldValue { animate() } }
        }

        init() {
            super.init(frame: CGRect(origin: .zero, size: Self.size))
            layer = CALayer()
            wantsLayer = true
            for (index, bar) in bars.enumerated() {
                let height = Self.heights[index]
                bar.frame = CGRect(x: CGFloat(index) * 2.53, y: (Self.size.height - height) / 2, width: 1.35, height: height)
                bar.cornerRadius = 0.67
                bar.backgroundColor = NSColor(obLilac).cgColor
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { nil }

        // A layer loses its animation when the view leaves the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            animate()
        }

        private func animate() {
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                guard moves, window != nil else { continue }
                let light = CAKeyframeAnimation(keyPath: "opacity")
                light.values = [0.3, 1, 0.3, 0.3]
                light.keyTimes = [0, 0.06, 0.42, 1]
                light.timingFunctions = [.linear, .easeInEaseOut, .linear].map(CAMediaTimingFunction.init(name:))
                light.duration = 1.67
                light.beginTime = bar.convertTime(CACurrentMediaTime(), from: nil) + 0.12 * Double(index)
                light.fillMode = .backwards
                light.repeatCount = .infinity
                bar.add(light, forKey: "light")
            }
        }
    }
}
