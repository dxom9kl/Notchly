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

        static func resolve(pid: pid_t, identifier: String, path: String) -> Self? {
            guard path.hasSuffix(".app"), MenuVisibilitySelection.isUserApp(identifier),
                  case .app(let main) = IconTarget(owner: path) else { return nil }
            let owner = main == path ? identifier : Bundle(path: main)?.bundleIdentifier ?? identifier
            guard MenuVisibilitySelection.isUserApp(owner) else { return nil }
            return Self(pid: pid, identifier: identifier, owner: owner)
        }

        /// These helpers publish a custom view or appear only after overflow
        /// has been expanded. Check both bundle IDs AND the real enclosing app.
        var knownStatusHelper: Bool {
            switch (owner, identifier) {
            case ("at.obdev.littlesnitch", "at.obdev.littlesnitch.agent"),
                 ("com.openai.codex", "com.openai.sky.app"): true
            default: false
            }
        }
    }

    /// Only keep aliases of status items the user actually selected. A scan
    /// after login, wake or a helper restart can legitimately be empty.
    /// Neither PID, app path, menu title nor the rest of the running apps is stored.
    struct Registry {
        private static let key = "panel.menuBar.statusClients"
        private let defaults: UserDefaults?
        private(set) var saved: [String: Set<String>]

        init(_ defaults: UserDefaults?) {
            self.defaults = defaults
            let map = defaults?.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
            saved = map.mapValues { Set($0) }
        }

        mutating func remember(_ aliases: [String: Set<String>], hidden: Set<String>) {
            var next = saved.filter { hidden.contains($0.key) }
            for (owner, ids) in aliases where hidden.contains(owner) {
                let helpers = ids.subtracting([owner])
                if !helpers.isEmpty { next[owner, default: []].formUnion(helpers) }
            }
            guard saved != next else { return }
            saved = next
            if next.isEmpty { defaults?.removeObject(forKey: Self.key) }
            else { defaults?.set(next.mapValues { $0.sorted() }, forKey: Self.key) }
        }

        /// A persisted rule is evidence for the app, but never for an
        /// unrelated app that reuses its PID. Prefer the actual AX publishers.
        func recover(live: [Client], reported: Set<pid_t>, hidden: Set<String>) -> [Client] {
            live.filter { client in
                guard !reported.contains(client.pid) else { return false }
                if client.knownStatusHelper || hidden.contains(client.identifier) { return true }
                guard hidden.contains(client.owner) else { return false }
                return saved[client.owner]?.contains(client.identifier) == true
            }
        }
    }

    struct Index {
        private(set) var groups: [String: [Client]] = [:]

        mutating func update(_ incoming: [Client], running: [pid_t: String], hidden: Set<String>,
                             keepVisible: Bool = false) {
            var clients = [pid_t: Client]()
            for (key, previous) in groups where keepVisible || hidden.contains(key) {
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
                case kAXButtonRole, kAXMenuBarItemRole, kAXMenuButtonRole, kAXCheckBoxRole, kAXPopUpButtonRole:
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
