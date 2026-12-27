import Foundation

@main
struct AwakeDetectionTests {
    static func main() {
        let t = Date(timeIntervalSince1970: 1_000)
        var activity = AwakeProgress()
        precondition(activity.update([:], at: t) == nil)
        precondition(activity.update([1: 20], at: t) == t + 90)
        // A stale sample, a lower byte count, or an idle process never
        // extends the deadline. Actual progress can start a new session.
        precondition(activity.update([1: 20], at: t + 80) == t + 90)
        precondition(activity.update([1: 10], at: t + 90) == nil)
        precondition(activity.update([1: 20], at: t + 100) == nil)
        // Leaving Tasks may suspend this detector while another keeps
        // sampling. Reopening it must not extend the idle deadline.
        precondition(activity.update(nil, at: t + 101) == nil)
        precondition(activity.update([1: 20], at: t + 110) == nil)
        precondition(activity.update([1: 30], at: t + 120) == t + 210)
        precondition(activity.update([1: 30, 2: 0], at: t + 130) == t + 220)
        precondition(activity.update([1: 30], at: t + 135) == t + 210)
        precondition(activity.expiration(after: t + 210) == nil)
        precondition(activity.update([1: 31], at: t + 211) == t + 301)
        precondition(activity.update([:], at: t + 212) == nil)
        precondition(activity.update([1: 31], at: t + 215) == t + 305)

        for name in ["Xcode", "Code", "XCBBuildService", "swift-language-server", "Code Helper", "HandBrake"] {
            precondition(AwakeDetection.work(name) == nil)
        }
        for name in ["swift-frontend", "swiftc", "clang", "rustc", "xcodebuild"] {
            precondition(AwakeDetection.work(name) == .build)
        }
        for name in ["HandBrakeCLI", "avconvert", "ffmpeg"] {
            precondition(AwakeDetection.work(name) == .conversion)
        }
        let chrome = "com.google.Chrome", zoom = "us.zoom.xos"
        precondition(!AwakeDetection.meeting(inputs: [], outputs: [zoom]))
        precondition(!AwakeDetection.meeting(inputs: ["com.apple.CoreSpeech"], outputs: [zoom]))
        precondition(!AwakeDetection.meeting(inputs: [chrome], outputs: ["com.apple.Safari"]))
        precondition(!AwakeDetection.meeting(inputs: [zoom + "other"], outputs: []))
        precondition(AwakeDetection.meeting(inputs: [zoom + ".helper"], outputs: []))
        precondition(AwakeDetection.meeting(inputs: [chrome + ".helper"], outputs: [chrome]))
        print("PASS — Awake progress deadlines, concurrent work, CLI jobs and active call signals")
    }
}
