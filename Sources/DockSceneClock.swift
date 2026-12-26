import SwiftUI

struct DockSceneFrame {
    var time:TimeInterval = 0
    var age:TimeInterval = 100
    var snow = 1.0
    var sky:DockTwilight = .evening
    var flashes = Set<String>()
    var pulse:CGFloat = 0
}

/// Only the scenery subscribes. The app row and its service objects don't
/// invalidate for every frame. The plate and the artwork above it stay in sync.
struct DockSceneClock<Content:View>: View {
    var theme:DockTheme
    var decor:DockDecor
    var moving:Bool
    var vertical:Bool
    var reaction:TimeInterval
    var content:(DockSceneFrame) -> Content

    @State private var phase = DockSceneMotion()
    @State private var badges = DockCargoBadges()
    @State private var flashes = Set<String>()
    @State private var flashTime:TimeInterval?
    @State private var snowTime:TimeInterval = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var running:Bool {
        guard moving && !reduce else { return false }
        switch theme {
        case .railway:return !vertical && decor.showTrain
        case .coffee:return !vertical && decor.garland
        case .winter:return decor.snow || (!vertical && decor.garland)
        case .rain:return decor.rain || (!vertical && decor.skyline && decor.lights)
        default:return true
        }
    }
    private var labels:[String:String] {
        guard !vertical,theme == .railway,decor.showTrain,decor.badges else { return [:] }
        return Dictionary(decor.cargo.map { ($0.id,$0.badge) },uniquingKeysWith:{ first,_ in first })
    }
    private var snow:TimeInterval {
        !vertical && decor.visible && theme == .winter && decor.snow ? decor.cleared:0
    }

    // While a scene is moving, the frame timestamp already advances the
    // snow cap. Wake a separate timer only for a static, visible scene.
    private var snowTimer:TimeInterval { running ? 0:snow }
    private var flashing:Bool { decor.animateBadges && !reduce && flashTime != nil }

    var body:some View {
        Group {
            if theme == .sunset,decor.visible,decor.localTime {
                TimelineView(.everyMinute) { minute in
                    scene(sky:.sky(at:minute.date))
                }
            } else { scene(sky:.evening) }
        }
        .onChange(of:running,initial:true) { _,new in
            phase.run(new,at:ProcessInfo.processInfo.systemUptime)
        }
        .onChange(of:labels,initial:true) { _,labels in
            let changed = badges.update(labels)
            guard !changed.isEmpty,decor.animateBadges,!reduce else { return }
            flashes = changed
            flashTime = ProcessInfo.processInfo.systemUptime
        }
        .task(id:flashing ? flashTime:nil) {
            guard flashing else {
                if flashTime != nil { flashTime = nil; flashes.removeAll() }
                return
            }
            do { try await Task.sleep(for:.milliseconds(1100)) } catch { return }
            flashTime = nil; flashes.removeAll()
        }
        .task(id:snowTimer) {
            guard snowTimer > 0 else { return }
            // After clearing a static scene, grow the cap in small steps.
            // Stop after one minute, or as soon as this panel is hidden.
            while !Task.isCancelled {
                snowTime = Date.timeIntervalSinceReferenceDate
                guard DockSceneMotion.snow(since:snow,at:snowTime) < 1 else { return }
                do { try await Task.sleep(for:.seconds(3),tolerance:.milliseconds(300)) } catch { return }
            }
        }
    }

    @ViewBuilder private func scene(sky:DockTwilight) -> some View {
        if running || flashing {
            TimelineView(.animation(minimumInterval:1.0/24)) { tick in
                content(frame(date:tick.date.timeIntervalSinceReferenceDate,sky:sky))
            }
        } else { content(frame(date:Date.timeIntervalSinceReferenceDate,sky:sky)) }
    }
    private func frame(date:TimeInterval,sky:DockTwilight) -> DockSceneFrame {
        let now = ProcessInfo.processInfo.systemUptime
        let pulse = max(0,min(1,(now-(flashTime ?? now))/1.1))
        return .init(time:phase.seconds(at:now),age:reaction > 0 && running ? date-reaction:100,
                     snow:DockSceneMotion.snow(since:snow,at:max(date,snowTime)),sky:sky,
                     flashes:flashes,pulse:reduce || !decor.animateBadges ? 0:sin(.pi*pulse))
    }
}
