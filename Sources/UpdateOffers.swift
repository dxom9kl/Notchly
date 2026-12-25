import Foundation

/// The two panels share one Sparkle session. Changing the active display or
/// workspace should not redisplay a dismissed scheduled reminder.
struct UpdateOffers {
    private var seen = Set<String>()
    mutating func shouldNotify(build:String,manual:Bool,preview:Bool) -> Bool {
        let id = build.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !preview,!manual,!id.isEmpty else { return false }
        return seen.insert(id).inserted
    }
}
