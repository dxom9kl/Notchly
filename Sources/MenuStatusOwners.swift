import ApplicationServices
import Foundation

/// The menu bar in macOS 27.2 is a window per display. Its grouping elements
/// belong to MenuBarAgent, but the actual buttons belong to the client apps.
/// Only traverse status-item containers. Don't read labels, titles or open menus.
enum MenuStatusOwners {
    /// An app and a nested menu helper may both publish a button. Keep their
    /// real process identities for AX, but offer a single choice for the app.
    struct Client: Equatable {
        let pid: pid_t
        let identifier: String
        let owner: String
    }

    struct Index {
        private(set) var groups: [String: [Client]] = [:]

        mutating func update(_ incoming: [Client], running: [pid_t: String], hidden: Set<String>) {
            var clients = [pid_t: Client]()
            for (key, previous) in groups where hidden.contains(key) {
                for client in previous where running[client.pid] == client.identifier { clients[client.pid] = client }
            }
            for client in incoming where running[client.pid] == client.identifier {
                clients[client.pid] = client
            }
            groups = Dictionary(grouping: clients.values, by: \.owner).mapValues { members in
                members.sorted { a, b in
                    if (a.identifier == a.owner) != (b.identifier == b.owner) { return a.identifier == a.owner }
                    return a.pid < b.pid
                }
            }
        }

        var aliases: [String: Set<String>] {
            groups.mapValues { Set($0.map(\.identifier)) }
        }
    }

    /// Apple may expose the next set of overflow buttons only after the first
    /// set disappears. Only include processes already running at the click.
    struct Sweep {
        let running: [pid_t: String]
        var keep = Set<String>()

        func additions(in index: Index) -> Set<String> {
            Set(index.groups.compactMap { owner, members in
                guard !keep.contains(owner), members.contains(where: { running[$0.pid] == $0.identifier }) else { return nil }
                return owner
            })
        }
    }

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
