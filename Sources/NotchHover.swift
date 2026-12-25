import Foundation

/// One pointer entry can finish as a hover or a click. Both share one tap.
@MainActor
final class NotchHover {
    private let tap: () -> Void
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var feedback: DispatchWorkItem?
    private var opening: DispatchWorkItem?
    private var tapped = false

    init(tap: @escaping () -> Void,
         schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
         }) {
        self.tap = tap
        self.schedule = schedule
    }

    func begin(delay: TimeInterval, eligible: @escaping () -> Bool, open: @escaping () -> Void) {
        guard opening == nil else { return }
        // Filter quick crossings, but acknowledge a resting pointer while the
        // finger is still on the trackpad. Keep the configured opening delay.
        let dwell = 0.05
        if delay > dwell {
            let work = DispatchWorkItem { [weak self] in
                guard let self, eligible() else { return }
                pulse()
            }
            feedback = work
            schedule(dwell, work)
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard eligible() else { cancel(); return }
            confirm()
            open()
        }
        opening = work
        schedule(delay, work)
    }

    private func pulse() {
        guard !tapped else { return }
        tapped = true
        tap()
    }

    func confirm() {
        pulse()
        cancel()
    }

    func cancel() {
        feedback?.cancel()
        opening?.cancel()
        feedback = nil
        opening = nil
        tapped = false
    }
}
