import Foundation

@main
@MainActor
struct AirPodsTests {
    static func main() {
        readsTheReport()
        recognizesModels()
        remindsOnce()
        followsConnections()
        print("PASS — AirPods report, models, low charge reminders and connections")
    }

    // The values are made up. The structure is the one macOS uses.
    static func report(_ connected: String, off: String = "") -> Data {
        Data(#"{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},"device_connected":[\#(connected)],"device_not_connected":[\#(off)]}]}"#.utf8)
    }
    static func device(_ product: String, _ levels: String, vendor: String = "0x004C") -> String {
        #"{"My headphones":{"device_vendorID":"\#(vendor)","device_productID":"\#(product)","device_minorType":"Headphones"\#(levels)}}"#
    }
    static func pro(_ left: Int, _ right: Int, _ box: Int = 88) -> Data {
        report(device("0x2027", #","device_batteryLevelLeft":"\#(left)%","device_batteryLevelRight":"\#(right)%","device_batteryLevelCase":"\#(box)%""#))
    }

    static func readsTheReport() {
        let all = AirPodsCharge(report: pro(64, 71), product: 0x2027)
        precondition(all == AirPodsCharge(left: 64, right: 71, box: 88) && all?.lowest == 64 && all?.isLow == false)
        // An almost empty case doesn't make the headphones low.
        precondition(AirPodsCharge(report: pro(64, 71, 3), product: 0x2027)?.isLow == false)
        precondition(AirPodsCharge(report: pro(64, 20), product: 0x2027)?.isLow == true)

        // The case has an entry of its own, without a model. Other devices are connected too.
        let mixed = report([#"{"My headphones":{"device_batteryLevelCase":"88%","device_services":"BLE"}}"#,
                            device("0x200F", #","device_batteryLevelLeft":"5%""#), device("0x2027", #","device_batteryLevelLeft":"5%""#, vendor: "0x054C"),
                            device("0x2027", #","device_batteryLevelRight":"40%""#)].joined(separator: ","))
        precondition(AirPodsCharge(report: mixed, product: 0x2027) == AirPodsCharge(right: 40))
        let max = report(device("0x201F", #","device_batteryLevelMain":"9 %""#, vendor: "0x004C (Apple)"))
        precondition(AirPodsCharge(report: max, product: 0x201F) == AirPodsCharge(single: 9))

        // Without usable levels there is nothing to show.
        for text in [report(""), report("", off: device("0x2027", #","device_batteryLevelLeft":"64%""#)), report(device("0x2027", "")),
                     report(device("0x2027", #","device_batteryLevelCase":"88%""#)), report(device("0x2027", #","device_batteryLevelLeft":"-","device_batteryLevelRight":"255%""#)),
                     Data(), Data("[]".utf8), Data(#"{"SPBluetoothDataType":"off"}"#.utf8), Data(#"{"SPBluetoothDataType":[{"device_connected":[{"My headphones":7}]}]}"#.utf8)] {
            precondition(AirPodsCharge(report: text, product: 0x2027) == nil)
        }
    }

    static func recognizesModels() {
        precondition(AirPodsModel.product(uid: "2027 4c") == 0x2027 && AirPodsModel.product(uid: "200F 4C") == 0x200F)
        for uid in ["2027 54c", "2027", "", "BuiltInSpeakerDevice", "Digital Mic", "2027 4c 1"] { precondition(AirPodsModel.product(uid: uid) == nil) }
        let known: [(AirPodsModel, [Int])] = [(.regular, [0x2002, 0x200F, 0x2013, 0x2019, 0x201B]), (.pro, [0x200E, 0x2014, 0x2024, 0x2027]), (.max, [0x200A, 0x201F])]
        for (model, products) in known { for product in products { precondition(AirPodsModel(product: product) == model) } }
        // Powerbeats, Beats Fit Pro, a phone and nothing at all.
        for other in [0x2003, 0x200B, 0x2012, 0x202F, 0x1234, 0] { precondition(AirPodsModel(product: other) == nil) }
        // The way to newer models: macOS has to sort the first ones like the list does.
        precondition(AirPodsModel.system(product: 0x2002) == .regular && AirPodsModel.system(product: 0x200E) == .pro
                     && AirPodsModel.system(product: 0x200A) == .max && AirPodsModel.system(product: 0x2012) == nil)
    }

    static func remindsOnce() {
        var reminder = LowChargeReminder()
        let levels: [(Int?, Bool)] = [(64, false), (21, false), (20, true), (19, false), (nil, false), (22, false), (20, false), (11, false),
                                      (10, true), (9, false), (12, false), (10, false), (31, false), (18, true), (4, true), (3, false)]
        for (step, (level, due)) in levels.enumerated() { precondition(reminder.isDue(level) == due, "step \(step)") }
        // Headphones that are almost empty at once need one reminder, not two.
        var empty = LowChargeReminder()
        precondition(empty.isDue(6) && !empty.isDue(5))
    }

    /// Stands in for macOS. The report is read on another thread.
    final class FakeMac: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Data?] = [nil], count = 0, delay = 0.0
        var connected: Int?
        var readings: Int { lock.withLock { count } }
        /// The last answer repeats.
        func answer(_ next: Data?..., after seconds: Double = 0) { lock.withLock { answers = next; count = 0; delay = seconds } }
        func report() -> Data? {
            let (answer, seconds) = lock.withLock {
                count += 1
                return (answers.count > 1 ? answers.removeFirst() : answers[0], delay)
            }
            Thread.sleep(forTimeInterval: seconds)
            return answer
        }
    }

    static func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
    static func expect(_ text: String, _ condition: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 10)
        while !condition(), Date() < end { wait(0.01) }
        precondition(condition(), text)
    }

    static func followsConnections() {
        let mac = FakeMac(), empty = report(device("0x2027", ""))
        var cards = 0
        // 100 times faster than in the app, so the regular reading comes every 0.6 s.
        let airpods = AirPods(connected: { mac.connected }, report: mac.report, pace: 0.01)
        airpods.announce = { cards += 1 }
        func change(to product: Int?) { mac.connected = product; airpods.devicesChanged() }

        mac.answer(pro(64, 71))
        change(to: 0x2027); wait(0.1)
        precondition(airpods.pair == nil && mac.readings == 0, "does nothing while it is off")
        airpods.enabled = true
        expect("finds a pair that is already there") { airpods.pair == .init(model: .pro, charge: .init(left: 64, right: 71, box: 88)) }
        change(to: nil); change(to: 0x2027); wait(0.2)
        precondition(airpods.pair != nil && cards == 0, "neither that pair nor a short dropout is a new connection")
        change(to: nil)
        expect("notices that the pair is gone") { airpods.pair == nil }

        mac.answer(empty, empty, pro(15, 71)); change(to: 0x2027)
        expect("waits for the levels of a new connection") { airpods.pair != nil }
        precondition(airpods.pair?.charge?.left == 15 && mac.readings == 3 && cards == 1, "shows one card, even with a low charge")
        mac.answer(pro(9, 71))
        expect("reminds at 10% without a new connection") { cards == 2 }
        precondition(airpods.pair?.charge?.left == 9)
        mac.answer(nil)
        expect("keeps reading") { mac.readings > 0 }
        wait(0.1)
        precondition(airpods.pair?.charge?.left == 9 && cards == 2, "a failed reading keeps the last levels")

        // Another pair takes over, and macOS never tells its charge.
        change(to: 0x201F)
        expect("gives up after a few attempts") { airpods.pair == .init(model: .max, charge: nil) }
        precondition(cards == 2, "there is no card without a charge")

        mac.answer(pro(64, 71), after: 0.2); change(to: 0x2027)
        expect("starts reading") { mac.readings > 0 }
        airpods.enabled = false
        precondition(airpods.pair == nil, "the switch hides the pair at once")
        wait(0.3)
        let readings = mac.readings
        change(to: 0x201F); wait(0.8)
        precondition(airpods.pair == nil && cards == 2 && mac.readings == readings, "ignores a late answer and stops reading")
    }
}
