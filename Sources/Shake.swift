import AppKit

/// Recognizes a quick shake from the places of the mouse: several turns, each after a real stroke, within a moment.
struct ShakeDetector {
    /// The shortest stroke that counts, in points.
    let stroke: CGFloat
    let turns: Int
    let moment: TimeInterval

    init(_ strength: PanelOptions.Bubble.Shake = .normal) {
        switch strength {
        case .light: (stroke, turns, moment) = (15, 3, 0.9)
        case .normal: (stroke, turns, moment) = (24, 4, 0.9)
        case .strong: (stroke, turns, moment) = (45, 5, 0.9)
        }
    }

    private struct Axis {
        /// The farthest place in the current direction.
        var edge: CGFloat?
        var direction: CGFloat = 0
        var turned: [TimeInterval] = []
    }
    private var axes = [Axis(), Axis()]

    /// Returns true once when a shake is complete, then starts over.
    mutating func add(_ point: CGPoint, at time: TimeInterval) -> Bool {
        for (index, place) in [point.x, point.y].enumerated() {
            guard let edge = axes[index].edge else { axes[index].edge = place; continue }
            let step = place - edge
            if axes[index].direction * step > 0 {
                axes[index].edge = place
            } else if abs(step) >= stroke {
                if axes[index].direction != 0 { axes[index].turned.append(time) }
                axes[index].direction = step > 0 ? 1 : -1
                axes[index].edge = place
            }
            axes[index].turned.removeAll { time - $0 > moment }
            if axes[index].turned.count >= turns {
                axes = [Axis(), Axis()]
                return true
            }
        }
        return false
    }
}

/// Follows files that are dragged anywhere on the Mac and tells when the mouse shakes them.
/// Only the press of the button comes as an event. While it is held, the watcher looks at the mouse by itself,
/// because apps handle a drag in a loop of their own and nobody promises the events of it to others.
@MainActor
final class DragWatcher {
    var shaken: (CGPoint) -> Void = { _ in }
    /// The drag is over, wherever the files went.
    var ended: () -> Void = {}
    var strength = PanelOptions.Bubble.Shake.normal
    private(set) var carrying = false
    private let board: NSPasteboard
    private var monitor: Any?
    private var timer: Timer?
    /// The number of the last drag that was already there when the button went down.
    private var count: Int
    private var looked = 0.0
    private var ignored = false
    private var detector = ShakeDetector()

    /// Files, pictures and files that an app promises to write, like those from a browser.
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    init(board: NSPasteboard = NSPasteboard(name: .drag)) {
        self.board = board
        count = board.changeCount
    }

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = enabled ? NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.follow(.leftMouseDown, NSEvent.mouseLocation, at: event.timestamp)
                    self?.look(every: 0.05)
                }
            } : nil
            if !enabled { follow(.leftMouseUp, .zero, at: 0) }
        }
    }

    private func look(every pause: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: pause, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let held = NSEvent.pressedMouseButtons & 1 != 0, before = self.carrying
                self.follow(held ? .leftMouseDragged : .leftMouseUp, NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime)
                // A shake needs a closer look than the wait for files.
                if self.carrying, !before { self.look(every: 0.01) }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func follow(_ type: NSEvent.EventType, _ point: CGPoint, at time: TimeInterval) {
        switch type {
        case .leftMouseDown:
            finish()
            count = board.changeCount
            ignored = false
        case .leftMouseDragged:
            if !carrying {
                // Most drags move windows or select text. They cost one look at a counter now and then.
                guard !ignored, time - looked > 0.03 else { return }
                looked = time
                guard board.changeCount != count else { return }
                count = board.changeCount
                guard board.availableType(from: Self.types) != nil else {
                    ignored = true
                    timer?.invalidate()
                    return
                }
                carrying = true
                detector = ShakeDetector(strength)
            }
            if detector.add(point, at: time) { shaken(point) }
        case .leftMouseUp:
            timer?.invalidate()
            timer = nil
            finish()
        default: break
        }
    }

    private func finish() {
        guard carrying else { return }
        carrying = false
        ended()
    }
}
