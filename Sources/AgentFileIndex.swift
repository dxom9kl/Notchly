import Foundation

/// Share transcript metadata only while the existing activity stream observes
/// that root. Without a working stream each request does a fresh enumeration.
/// The index never stores transcript text, questions or service credentials.
final class AgentFileIndex: @unchecked Sendable {
    static let shared = AgentFileIndex()

    struct Entry: Equatable {
        let url: URL
        let changed: Date
        let size: Int
    }

    private let lock = NSLock()
    private var observed: [String: Folder] = [:]

    func start(_ roots: [URL]) {
        lock.withLock {
            for root in roots {
                let folder = observed[root.path] ?? Folder()
                folder.users += 1
                observed[root.path] = folder
            }
        }
    }

    func stop(_ roots: [URL]) {
        lock.withLock {
            for root in roots {
                guard let folder = observed[root.path] else { continue }
                folder.users -= 1
                if folder.users == 0 { observed[root.path] = nil }
            }
        }
    }

    func invalidate(_ roots: [URL]) {
        lock.withLock {
            for root in roots { observed[root.path]?.invalidate() }
        }
    }

    func changed(_ files: [URL]) {
        lock.withLock {
            for file in files where file.pathExtension == "jsonl" {
                let path = file.path
                for (root, folder) in observed where path.hasPrefix(root + "/") {
                    let relative = path.dropFirst(root.count + 1)
                    guard !relative.hasPrefix("."), !relative.contains("/.") else { continue }
                    folder.mark(file)
                }
            }
        }
    }

    func entries(in directory: URL, since: Date, shallow: Bool = false, now: Date? = nil) -> [Entry] {
        let root = Self.physical(directory)
        let folder = lock.withLock { observed[root.path] } ?? Folder()
        return folder.read(root, since: since, shallow: shallow, now: now)
    }

    static func physical(_ url: URL) -> URL {
        guard let path = try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath else { return url }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private final class Folder {
        var users = 0 // guarded by the index lock
        // FSEvents must not wait for a recursive scan. Changes that arrive
        // during a scan are picked up on the next read.
        private let events = NSLock()
        private var dirty = Set<URL>()
        private var rebuild = true
        func mark(_ file: URL) {
            events.withLock {
                if dirty.count >= 2048 { rebuild = true }
                if !rebuild { dirty.insert(file) }
            }
        }
        func invalidate() { events.withLock { rebuild = true } }

        private let reading = NSLock()
        private var records: [URL: Entry] = [:]
        private var nested = false
        private var earliest = Date.distantFuture
        // A missed individual event must eventually heal, even when FSEvents
        // did not signal a gap. Normal metadata checks reuse the same tree.
        private var rebuiltAt = Date.distantPast
        private let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey,
                                                  .contentModificationDateKey, .fileSizeKey]

        private func update(_ url: URL, info: URLResourceValues?) {
            guard let info, info.isRegularFile == true, info.isSymbolicLink != true,
                  let stamp = info.contentModificationDate, stamp >= earliest else {
                records[url] = nil
                return
            }
            records[url] = Entry(url: url, changed: stamp, size: info.fileSize ?? 0)
        }

        func read(_ root: URL, since: Date, shallow: Bool, now clock: Date?) -> [Entry] {
            reading.lock()
            defer { reading.unlock() }
            let now = clock ?? Date()
            let (reset, pending) = events.withLock {
                defer { dirty = []; rebuild = false }
                return (rebuild, dirty)
            }
            let depth = root.pathComponents.count + 2
            if reset || (!shallow && !nested) || since < earliest || now < rebuiltAt || now.timeIntervalSince(rebuiltAt) >= 300 {
                rebuiltAt = now
                records.removeAll(keepingCapacity: true)
                nested = nested || !shallow
                // Keep enough metadata for the widest consumer (monthly limits).
                earliest = min(since, now - 32 * 86_400)
                guard let paths = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants])
                    else { invalidate(); return [] }
                for case let file as URL in paths {
                    if Task.isCancelled { invalidate(); return [] }
                    if nested && file.pathExtension != "jsonl" { continue }
                    let info = try? file.resourceValues(forKeys: keys)
                    if !nested && paths.level > 1 && info?.isDirectory == true { paths.skipDescendants() }
                    if file.pathExtension == "jsonl" { update(file, info: info) }
                }
            } else {
                for var file in pending where nested || file.pathComponents.count <= depth {
                    file.removeAllCachedResourceValues()
                    update(file, info: try? file.resourceValues(forKeys: keys))
                }
            }
            return records.values.filter { $0.changed >= since && (!shallow || $0.url.pathComponents.count <= depth) }
                .sorted { $0.changed == $1.changed ? $0.url.path < $1.url.path : $0.changed > $1.changed }
        }
    }
}
