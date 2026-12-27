import Foundation

/// A published transfer can remain in Finder while stalled. A process can
/// also be paused without exiting. Neither is evidence of ongoing work.
struct AwakeProgress {
    private var samples: [Int: (high: Int64, changed: Date)] = [:]

    /// An unobserved source (nil) is different from a scan with no live
    /// tasks ([:]). Only the latter can clear the previous high-water marks.
    mutating func update(_ counters: [Int:Int64]?, at now: Date) -> Date? {
        guard let counters else { return nil }
        samples = samples.filter { counters[$0.key] != nil }
        for (id, value) in counters where samples[id] == nil || value > (samples[id]?.high ?? 0) {
            samples[id] = (value, now)
        }
        return expiration(after: now)
    }

    func expiration(after now: Date) -> Date? {
        guard let latest = samples.values.map(\.changed).max(), latest + 90 > now else { return nil }
        return latest + 90
    }
}

enum AwakeDetection {
    enum Work: Equatable { case build, conversion }

    // Avoid IDEs, language servers and background daemons that stay open
    // between builds. Read executable names only, never arguments or files.
    static func work(_ executable: String) -> Work? {
        switch executable {
        case "swiftc", "swift-frontend", "swift-build", "xcodebuild", "clang", "clang++",
             "gcc", "g++", "rustc", "ninja", "cmake", "make", "gmake", "javac":
            return .build
        case "ffmpeg", "HandBrakeCLI", "avconvert":
            return .conversion
        default: return nil
        }
    }

    private static let calls = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.apple.FaceTime",
        "com.apple.avconferenced", "com.hnc.Discord", "com.tinyspeck.slackmacgap",
        "com.cisco.webex", "Cisco-Systems.Spark", "net.whatsapp.WhatsApp",
        "org.telegram.desktop", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop"
    ]
    private static let browsers = [
        "com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac", "org.mozilla.firefox",
        "company.thebrowser.Browser", "com.brave.Browser", "com.operasoftware.Opera"
    ]

    static func meeting(inputs: Set<String>, outputs: Set<String>) -> Bool {
        func matches(_ bundle: String, _ prefix: String) -> Bool {
            bundle == prefix || bundle.hasPrefix(prefix + ".")
        }
        for input in inputs {
            if calls.contains(where: { matches(input, $0) }) { return true }
            // Browser dictation alone is not a meeting. Also require an
            // active output stream from this browser, never inspect tabs.
            if let browser = browsers.first(where: { matches(input, $0) }),
               outputs.contains(where: { matches($0, browser) }) { return true }
        }
        return false
    }
}
