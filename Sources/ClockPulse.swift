import Foundation
import Combine

/// Every visible Dock shares one timer. Minute-only faces don't get a redraw
/// from a seconds tile, and all clocks stop when their last bar is hidden.
@MainActor
final class ClockPulse {
    @MainActor final class Channel:ObservableObject {
        @Published fileprivate(set) var date = Date()
    }
    let minutes = Channel()
    let seconds = Channel()
    private(set) var cadence = 0
    private var ticks: AnyCancellable?
    private var signals = Set<AnyCancellable>()
    private let live:Bool
    init(live:Bool = true) { self.live = live }

    func use(_ widgets:Set<DockWidget>) {
        let desired = widgets.contains(.seconds) ? 1 : widgets.contains(where:{
            $0.group == .time || [.dayNumber,.dateLine,.monthDots,.yearDots,.week,.calendar].contains($0)
        }) ? 60:0
        if cadence == desired { return }
        cadence = desired
        ticks = nil;signals.removeAll()
        guard desired != 0 else { return }
        refresh()
        guard live else { return }
        for name in [NSNotification.Name.NSSystemTimeZoneDidChange,.NSSystemClockDidChange] {
            NotificationCenter.default.publisher(for:name).receive(on:DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }.store(in:&signals)
        }
    }
    func refresh() {
        guard cadence != 0 else { return }
        let now = Date()
        advance(now,force:true)
        guard live else { return }
        ticks = nil
        let unit = TimeInterval(cadence)
        let boundary = (floor(now.timeIntervalSinceReferenceDate/unit)+1)*unit
        let timer = Timer(fire:Date(timeIntervalSinceReferenceDate:boundary),interval:unit,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance(.now) }
        }
        timer.tolerance = cadence == 1 ? 0.065:0.28
        RunLoop.main.add(timer,forMode:.common)
        ticks = AnyCancellable { timer.invalidate() }
    }
    func advance(_ now:Date,force:Bool = false) {
        guard cadence != 0 else { return }
        if cadence == 1 { seconds.date = now }
        if force || floor(minutes.date.timeIntervalSinceReferenceDate/60) != floor(now.timeIntervalSinceReferenceDate/60) {
            minutes.date = now
        }
    }
}
