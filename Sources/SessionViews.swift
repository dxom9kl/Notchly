import AppKit
import SwiftUI

extension ClaudeSession {
    var tone: Color {
        switch state {
        case .waiting: obAmber
        case .done: obGreen
        case .failed: obCoral
        case .working, .idle: obLilac
        }
    }
    var badge: String {
        switch state {
        case .waiting: need == .permission ? "hand.raised.circle.fill" : need == .answer ? "questionmark.circle.fill" : "ellipsis.circle.fill"
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .working, .idle: "circle.fill"
        }
    }
}

/// A session of Claude Code beside the camera. The ring runs while it works and glows while it waits for the user.
struct SessionMark: View {
    let session: ClaudeSession
    var count = 1
    var side: CGFloat = 21
    var moves = true
    @Environment(\.accessibilityReduceMotion) private var lowMotion

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                if moves && !lowMotion {
                    LiveRing(waiting: session.state == .waiting)
                } else {
                    Circle().stroke(.white.opacity(0.18), lineWidth: LiveRing.line)
                    Circle().trim(from: 0, to: session.state == .waiting ? 1 : 0.3)
                        .stroke(session.tone, style: StrokeStyle(lineWidth: LiveRing.line, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                AgentIcon(agent: .claude, side: side - 8)
            }
            .frame(width: side, height: side)
            if count > 1 {
                Text(verbatim: String(count)).font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(obLilac)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude Code, \(session.project): \(session.note)")
    }
}

/// The ring of a working or waiting session. Core Animation runs it outside the app, because it can go on for hours.
private struct LiveRing: NSViewRepresentable {
    static let line: CGFloat = 2.2
    let waiting: Bool

    func makeNSView(context: Context) -> Ring { Ring() }
    func updateNSView(_ ring: Ring, context: Context) { ring.waiting = waiting }

    final class Ring: NSView {
        private let track = CAShapeLayer(), arc = CAShapeLayer()
        var waiting = false { didSet { if waiting != oldValue { animate() } } }

        init() {
            super.init(frame: .zero)
            layer = CALayer()
            wantsLayer = true
            for shape in [track, arc] {
                shape.fillColor = nil
                shape.lineWidth = LiveRing.line
                shape.lineCap = .round
                layer?.addSublayer(shape)
            }
            track.strokeColor = NSColor.white.withAlphaComponent(0.18).cgColor
        }

        required init?(coder: NSCoder) { nil }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            let box = bounds.insetBy(dx: LiveRing.line / 2, dy: LiveRing.line / 2)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for shape in [track, arc] {
                shape.frame = bounds
                shape.path = CGPath(ellipseIn: box, transform: nil)
            }
            CATransaction.commit()
        }

        // A layer loses its animation when the view leaves the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            animate()
        }

        private func animate() {
            arc.removeAllAnimations()
            arc.strokeColor = NSColor(waiting ? obAmber : obLilac).cgColor
            arc.strokeEnd = waiting ? 1 : 0.3
            guard window != nil else { return }
            if waiting {
                let glow = CABasicAnimation(keyPath: "opacity")
                glow.fromValue = 1
                glow.toValue = 0.35
                glow.duration = 0.9
                glow.autoreverses = true
                glow.repeatCount = .infinity
                arc.add(glow, forKey: "glow")
            } else {
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.fromValue = 0
                turn.toValue = -2 * Double.pi
                turn.duration = 1.1
                turn.repeatCount = .infinity
                arc.add(turn, forKey: "turn")
            }
        }
    }
}

/// The session that matters most, on the left of the camera above every page of the open panel. A click brings its app forward.
struct SessionPill: View {
    @ObservedObject var sessions: Sessions
    /// The width of the camera and of the panel, before the panel is scaled.
    let camera: CGFloat
    let width: CGFloat
    var moves = true

    var body: some View {
        let room = (width - camera) / 2 - SectionID.margin - 10
        if let session = sessions.waiting ?? sessions.working.first, room >= 60 {
            Button { sessions.bringForward(session) } label: {
                HStack(spacing: 7) {
                    SessionMark(session: session, side: 20, moves: moves)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: session.project).font(.system(size: 11.5, weight: .semibold))
                        Text(session.state == .working && sessions.working.count > 1 ? tr("Працюють: \(sessions.working.count)", "\(sessions.working.count) working") : session.note)
                            .font(.system(size: 9.5, weight: .medium)).foregroundStyle(session.state == .waiting ? obAmber : .white.opacity(0.6)).minimumScaleFactor(0.8)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(width: room, height: SectionID.topHeight).contentShape(Rectangle())
            }
            .buttonStyle(SoftAction()).padding(.leading, SectionID.margin)
            .help(Sessions.appName(session).map { tr("Відкрити \($0)", "Open \($0)") } ?? session.note)
            .transition(.opacity)
        }
    }
}

/// A session waits for the user, is done or has failed. A click brings forward the app that shows it.
struct SessionCard: View {
    let session: ClaudeSession
    let still: Bool
    @State private var shown = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(session.tone.opacity(0.10))
                Circle().stroke(.white.opacity(0.13), lineWidth: 4)
                Circle().trim(from: 0, to: shown || session.state != .done ? 1 : 0.7)
                    .stroke(session.tone, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                AgentIcon(agent: .claude, side: 38)
            }
            .frame(width: 62, height: 62)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: session.badge).font(.system(size: 19, weight: .bold)).symbolRenderingMode(.palette)
                    .foregroundStyle(.black, session.tone).background(.black, in: Circle().inset(by: -2))
                    .scaleEffect(shown ? 1 : 0.1).opacity(shown ? 1 : 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: session.project).font(.system(size: 14.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(session.note).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.66)).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            if let app = Sessions.appName(session) {
                HStack(spacing: 4) {
                    Text(verbatim: app).lineLimit(1)
                    Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .bold))
                }
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(session.state == .waiting ? obAmber : obLilac).fixedSize()
                .padding(.horizontal, 11).frame(height: 27).background((session.state == .waiting ? obAmber : obLilac).opacity(0.16), in: Capsule())
                .help(tr("Відкрити \(app)", "Open \(app)"))
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 12)
        .frame(width: ChargeCard.size.width, height: ChargeCard.size.height)
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(still ? nil : .spring(response: 0.5, dampingFraction: 0.7).delay(0.25)) { shown = true } }
    }
}
