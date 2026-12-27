import Foundation
import IOKit.ps

@main
@MainActor
struct PowerTests {
    static func main() {
        readsTheBattery()
        announcesOnce()
        widgetsOnBattery()
        chargerAcrossDockVisibility()
        _ = PowerSystem.sample()
        print("PASS — battery details, news about a charger, a slipping plug and the switch")
    }

    static func wait(until done: () -> Bool) -> Bool {
        let end = Date() + 10
        while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.005) }
        return done()
    }

    // Made-up values in the form that macOS uses.
    static func battery(_ changes: [String: Any] = [:]) -> [String: Any] {
        [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSCurrentCapacityKey: 43,
         kIOPSMaxCapacityKey: 100, kIOPSIsChargingKey: true, kIOPSTimeToFullChargeKey: 62].merging(changes) { $1 }
    }

    static func readsTheBattery() {
        let adapter: [String: Any] = [kIOPSPowerAdapterWattsKey: 35]
        precondition(PowerState(battery: battery(), adapter: adapter, magSafe: true)
                     == PowerState(level: 43, plug: .magSafe, watts: 35, minutes: 62))
        // Right after the connection macOS doesn't know the time and the power yet.
        precondition(PowerState(battery: battery([kIOPSTimeToFullChargeKey: -1]), adapter: nil, magSafe: false)
                     == PowerState(level: 43, plug: .usb))
        precondition(PowerState(battery: battery(), adapter: [kIOPSPowerAdapterWattsKey: 0], magSafe: true)?.watts == nil)
        precondition(PowerState(battery: battery([kIOPSCurrentCapacityKey: 3010, kIOPSMaxCapacityKey: 7000]), adapter: nil, magSafe: true)?.level == 43)

        // A full battery doesn't charge, whatever the other values say.
        for full: [String: Any] in [[kIOPSCurrentCapacityKey: 100], [kIOPSCurrentCapacityKey: 99, kIOPSIsChargedKey: true]] {
            let state = PowerState(battery: battery(full), adapter: nil, magSafe: true)
            precondition(state?.isFull == true && state?.isCharging == false && state?.minutes == nil)
        }
        // macOS can stop at 80 percent to protect the battery.
        let resting = PowerState(battery: battery([kIOPSCurrentCapacityKey: 80, kIOPSIsChargingKey: false]), adapter: nil, magSafe: true)
        precondition(resting?.isFull == false && resting?.isCharging == false && resting?.minutes == nil)

        for other: [String: Any] in [[kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue], [kIOPSTypeKey: kIOPSUPSType], [kIOPSMaxCapacityKey: 0]] {
            precondition(PowerState(battery: battery(other), adapter: adapter, magSafe: true) == nil)
        }
        precondition(PowerState(battery: [:], adapter: adapter, magSafe: true) == nil)
    }

    static func widgetsOnBattery() {
        let unplugged = battery([kIOPSPowerSourceStateKey:kIOPSBatteryPowerValue,kIOPSTimeToEmptyKey:174,kIOPSIsChargingKey:false])
        let reading = PowerState.snapshot(battery:unplugged,adapter:nil,magSafe:false)
        precondition(reading?.level == 43 && reading?.onAC == false && reading?.minutes == 174 && reading?.isCharging == false)
        let unknown = battery([kIOPSPowerSourceStateKey:kIOPSBatteryPowerValue,kIOPSTimeToEmptyKey:-1])
        precondition(PowerState.snapshot(battery:unknown,adapter:nil,magSafe:false)?.minutes == nil)
        precondition(PowerState.snapshot(battery:[:],adapter:nil,magSafe:false) == nil)
        var value = reading
        var reads = 0,news = 0
        let meter = Power(read:{ reads += 1;return value },pace:0.05)
        meter.announce = { _ in news += 1 }
        meter.inDock = true
        precondition(meter.battery == reading && meter.state == nil)
        value = PowerState(level:44)
        meter.changed()
        precondition(meter.battery == value && meter.state == nil && news == 0)
        meter.enabled = true
        precondition(meter.state == value && news == 0)
        value = reading
        meter.changed()
        precondition(meter.battery == reading && meter.state != nil && wait { meter.state == nil })
        value = PowerState(level:45)
        meter.changed()
        precondition(news == 1 && meter.battery == value)
        meter.suspended = true
        let before = reads
        meter.changed()
        precondition(meter.battery == nil && reads == before)
        meter.suspended = false
        precondition(news == 1 && meter.battery == value)
        meter.inDock = false
        meter.enabled = false
        let after = reads
        meter.changed()
        precondition(meter.battery == nil && reads == after)
    }

    static func chargerAcrossDockVisibility() {
        let battery = PowerState(level:54,isCharging:false,onAC:false)
        let adapter = PowerState(level:54,isCharging:false)
        var reading = battery
        var news: [PowerState] = []
        let meter = Power(read:{ reading },pace:0.05)
        meter.announce = { news.append($0) }
        meter.enabled = true
        meter.inDock = true
        meter.suspended = true
        meter.inDock = false
        reading = adapter
        meter.suspended = false
        meter.inDock = true
        meter.changed()
        precondition(news == [adapter])

        // Don't replay an event on a short contact bounce.
        reading = battery
        meter.changed()
        reading = adapter
        meter.changed()
        precondition(news.count == 1)
        reading = battery
        meter.changed()
        precondition(wait { meter.state == nil })
        reading = adapter
        // Dock refresh before delivery of the IOKit change.
        meter.inDock = false
        meter.changed()
        precondition(news == [adapter,adapter])
        meter.enabled = false
    }

    static func announcesOnce() {
        var now: PowerState? = PowerState(level: 43)
        var news: [PowerState] = []
        let power = Power(read: { now }, pace: 0.05)
        power.announce = { news.append($0) }
        power.changed()
        precondition(power.state == nil && news.isEmpty)
        // A charger that was already there is not news.
        power.enabled = true
        precondition(power.state == now && news.isEmpty)

        now = nil
        power.changed()
        precondition(power.state != nil)
        precondition(wait { power.state == nil } && news.isEmpty)

        now = PowerState(level: 43)
        power.changed()
        precondition(news == [PowerState(level: 43)])
        // The details arrive later and belong to the same news.
        now?.watts = 35
        precondition(wait { power.state?.watts == 35 } && news.count == 1)
        // The contact slips for a moment.
        now = nil
        power.changed()
        now = PowerState(level: 44)
        power.changed()
        precondition(power.state?.level == 44 && news.count == 1)

        power.enabled = false
        now = nil
        power.changed()
        now = PowerState(level: 45)
        power.changed()
        precondition(power.state == nil && news.count == 1)
    }
}
