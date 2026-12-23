import ApplicationServices
import Foundation

/// The menu bar in macOS 27.2 is a window per display. Its grouping elements
/// belong to MenuBarAgent, but the actual buttons belong to the client apps.
/// Only traverse status-item containers. Don't read labels, titles or open menus.
enum MenuStatusOwners {
    static func find<Node>(in windows: [Node], host: pid_t, candidates: Set<pid_t>,
                           pid: (Node) -> pid_t?, role: (Node) -> String?,
                           children: (Node) -> [Node]) -> [(pid: pid_t, button: Node)] {
        var found: [(pid: pid_t, button: Node)] = []
        var seen = Set<pid_t>()
        var budget = 512
        func visit(_ element: Node, depth: Int) {
            guard depth <= 5, budget > 0, seen.count < candidates.count else { return }
            budget -= 1
            guard let owner = pid(element) else { return }
            if owner == host {
                // The overflow control belongs to the host. It must never
                // become a selectable app or a click target.
                guard role(element) == kAXGroupRole else { return }
            } else {
                guard candidates.contains(owner), !seen.contains(owner) else { return }
                switch role(element) {
                case kAXButtonRole, kAXMenuBarItemRole, kAXMenuButtonRole:
                    seen.insert(owner)
                    found.append((owner, element))
                    return
                case kAXGroupRole: break
                default: return
                }
            }
            for part in children(element) { visit(part, depth: depth + 1) }
        }
        for window in windows {
            for slot in children(window) { visit(slot, depth: 1) }
        }
        return found
    }
}
