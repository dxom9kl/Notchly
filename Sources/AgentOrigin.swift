import Foundation
import Darwin

/// Display only the last directory component. The session file, full working
/// directory and command lines never cross into the view model.
struct AgentOrigin: Equatable {
    struct Host: Equatable {
        let pid: pid_t
        let started: UInt64
        let name: String
        let viaClaude: Bool
    }
    enum Client: Equatable { case desktop, terminal, editor, unknown }
    let project: String?
    let client: Client
    let host: Host?

    private struct Metadata: Decodable {
        struct Payload: Decodable {
            let cwd, originator: String?
            let source: String?
        }
        let type, cwd: String?
        let payload: Payload?
    }

    static func projectName(_ cwd: String?) -> String? {
        guard let cwd, cwd.hasPrefix("/"), cwd.utf8.count <= 4096,
              cwd.trimmingCharacters(in: CharacterSet(charactersIn: "/")) != NSHomeDirectory().dropFirst(),
              let part = cwd.split(separator: "/").last,
              part != ".", part != ".." else { return nil }
        let clean = part.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        }
        let name = String(String.UnicodeScalarView(clean)).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(96))
    }

    /// A directory such as "app" must not select "app-beta" or "myapp".
    static func matches(_ title: String, project: String) -> Bool {
        guard !project.isEmpty else { return false }
        func part(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || "_.-".contains(ch) }
        var start = title.startIndex
        while start < title.endIndex, let hit = title.range(of: project, options: .caseInsensitive,
                                                             range: start..<title.endIndex) {
            if (hit.lowerBound == title.startIndex || !part(title[title.index(before:hit.lowerBound)])) &&
               (hit.upperBound == title.endIndex || !part(title[hit.upperBound])) { return true }
            start = hit.upperBound
        }
        return false
    }

    /// Only the metadata envelope is decoded, once per live session on the
    /// watcher queue. A Claude transcript can start with several other records.
    static func read(_ file: URL?, agent: Agent, project: String? = nil, owner: pid_t? = nil) -> Self {
        var name = project
        var client = Client.unknown
        if let file, let stream = try? FileHandle(forReadingFrom: file) {
            defer { try? stream.close() }
            if let data = try? stream.read(upToCount: 96 << 10) {
                let decoder = JSONDecoder()
                for line in data.split(separator: 10, maxSplits: agent == .codex ? 1 : 24).prefix(agent == .codex ? 1 : 24) {
                    guard let record = try? decoder.decode(Metadata.self, from: line) else { continue }
                    if agent == .codex, record.type == "session_meta", let meta = record.payload {
                        name = projectName(meta.cwd)
                        if meta.originator == "Codex Desktop" { client = .desktop }
                        else if meta.source == "exec" || meta.source == "cli" { client = .terminal }
                        else if meta.source == "vscode" { client = .editor }
                        break
                    }
                    if agent == .claude, let value = projectName(record.cwd) {
                        name = name ?? value
                        break
                    }
                }
            }
        }
        // A pid in a status file is only a hint. It must belong to the agent.
        var host = owner.flatMap { hostForProcess($0, agent: agent) }
        if host == nil, let file {
            let hosts = readers(of: file, agent: agent).compactMap { hostForProcess($0, agent: agent) }
            if let first = hosts.first, hosts.allSatisfy({ $0 == first }) { host = first }
        }
        return Self(project: name, client: client, host: host)
    }

    // Restrict the relatively expensive open-file query to candidate process
    // groups, never all open descriptors on the Mac. No shell commands or argv.
    private static func readers(of file: URL, agent: Agent) -> [pid_t] {
        var processes = [pid_t](repeating: 0, count: 4096)
        let bytes = Int32(processes.count * MemoryLayout<pid_t>.stride)
        let count = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &processes, bytes)
        guard count > 0 else { return [] }
        let expected = agent == .codex ? "codex" : "claude"
        var buffer = [CChar](repeating: 0, count: 64)
        var groups = Set<pid_t>()
        for pid in processes.prefix(Int(count) / MemoryLayout<pid_t>.stride) where pid > 1 {
            guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let name = String(cString: buffer).lowercased()
            if name == expected || name == expected + "-cli" || name.hasPrefix(expected + "-aarch64") ||
               name.hasPrefix(expected + "-x86_64") {
                let group = getpgid(pid)
                if group > 1 { groups.insert(group) }
            }
        }
        var result = [pid_t]()
        for group in groups {
            let length = proc_listpidspath(UInt32(PROC_PGRP_ONLY), UInt32(group), file.path,
                                           UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY), &processes, bytes)
            if length > 0 { result += processes.prefix(Int(length) / MemoryLayout<pid_t>.stride) }
        }
        return result
    }

    static func process(_ pid: pid_t) -> (pid_t, UInt64)? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let bytes = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, bytes) == bytes,
              info.pbi_uid == getuid() else { return nil }
        return (pid_t(info.pbi_ppid), info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec)
    }

    /// Resolve the nearest enclosing app, skipping embedded CLI helpers. In
    /// particular, Warp → shell → Claude Code → codex belongs to Warp.
    static func hostForProcess(_ owner: pid_t, agent: Agent) -> Host? {
        var pid = owner, viaClaude = false
        var enclosing: Host?
        var buffer = [CChar](repeating: 0, count: 4096)
        for depth in 0..<20 {
            guard let (parent, born) = process(pid),
                  proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { break }
            let path = String(cString: buffer)
            let binary = (path as NSString).lastPathComponent.lowercased()
            if depth == 0 {
                let expected = agent == .codex ? "codex" : "claude"
                var name = [CChar](repeating: 0, count: 64)
                let found = proc_name(pid, &name, UInt32(name.count)) > 0 ? String(cString: name).lowercased() : ""
                guard binary == expected || found == expected || binary.hasPrefix(expected + "-") ||
                      (agent == .claude && path.contains("/claude/versions/")) else { return nil }
            } else if binary == "claude" || path.contains("/claude/versions/") {
                viaClaude = agent == .codex
            }
            if let suffix = path.range(of: ".app/Contents/MacOS/", options: .backwards),
               !path[..<suffix.lowerBound].contains(".app/") {
                let label = (String(path[..<suffix.lowerBound]) as NSString).lastPathComponent
                if let enclosing, enclosing.name != label { break }
                if !label.isEmpty { enclosing = Host(pid: pid, started: born, name: label, viaClaude: viaClaude) }
            }
            pid = parent
        }
        return enclosing
    }
}
