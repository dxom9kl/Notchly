import Darwin
import Foundation

/// Private handoff files live for one bubble. A separate directory per
/// operation lets two sends use the same name without touching either result.
@MainActor
final class BubbleWorkspace {
    private let root: URL
    private var jobs: [UUID: Task<[URL], Error>] = [:]
    private var owned: [String: Entry] = [:]

    init(root: URL? = nil) {
        self.root = (root ?? FileManager.default.temporaryDirectory).resolvingSymlinksInPath()
    }

    func prepare(_ urls: [URL], names: [URL: String]) async throws -> [URL] {
        try Task.checkCancellation()
        let indexes = urls.indices.filter { names[urls[$0]] != nil && names[urls[$0]] != urls[$0].lastPathComponent }
        guard !indexes.isEmpty else { return urls }
        let copies = try await perform { directory in
            try await Self.materialize(urls, indexes: indexes, names: names, in: directory)
        }
        var result = urls
        for (index, copy) in Swift.zip(indexes, copies) { result[index] = copy }
        return result
    }

    func zip(_ urls: [URL], names: [URL: String], title: String) async throws -> URL {
        var stem = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".zip") { stem.removeLast(4) }
        try Self.validate(stem)
        let name = stem + ".zip"
        try Self.validate(name)
        let result = try await perform { directory in
            let indexes = urls.indices.filter { names[urls[$0]] != nil && names[urls[$0]] != urls[$0].lastPathComponent }
            let staging = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { Self.clean(staging) }
            // Resolve collisions the same way as a direct send. Stage each source
            // just once under its final name, even when the user renamed it.
            let targets = try Self.targets(urls, indexes: indexes, names: names, in: staging)
            let aliases = Dictionary(uniqueKeysWithValues: Swift.zip(indexes, targets.map(\.lastPathComponent)))
            // Publish across directories, even for a case-only change such as
            // Archive.zip -> archive.zip on a case-insensitive APFS volume.
            let archive = try await ShelfActions.archive(urls, in: staging, aliases: aliases)
            let output = directory.appendingPathComponent(name, isDirectory: false)
            try StudioCommit.publish(archive, at: output)
            return [output]
        }
        return result[0]
    }

    func owns(_ url: URL) -> Bool { url.isFileURL && owned[url.path] != nil }

    // Enqueue synchronously before returning to AppKit. Closing the bubble or
    // discarding its files can then only clean them up AFTER a pending handoff.
    private static let handoff = DispatchQueue(label: "Notchly.bubble.handoff", qos: .userInitiated, autoreleaseFrequency: .workItem)

    static func adopt(_ urls: [URL], in folder: URL, completion: @escaping @MainActor ([URL: URL]) -> Void) {
        handoff.async {
            let result = copies(urls, in: folder)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private nonisolated static func copies(_ urls: [URL], in folder: URL) -> [URL: URL] {
        let fm = FileManager.default
        let staging = folder.appendingPathComponent(".handoff-" + UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return [:] }
        defer { clean(staging) }
        var result = [URL: URL](), next = [String: Int]()
        for (index, url) in urls.enumerated() where result[url] == nil {
            let name = url.lastPathComponent
            guard url.isFileURL, !name.isEmpty, name != ".", name != "..", !name.contains("/") else { continue }
            let source = staging.appendingPathComponent(String(index), isDirectory: url.hasDirectoryPath)
            do {
                try fm.copyItem(at: url, to: source)
                let ext = url.hasDirectoryPath || url.pathExtension.isEmpty ? "" : "." + url.pathExtension
                let stem = String(name.dropLast(ext.count))
                var n = next[name] ?? 1
                while true {
                    let candidate = n == 1 ? name : "\(stem) \(n)\(ext)"
                    let destination = folder.appendingPathComponent(candidate, isDirectory: url.hasDirectoryPath)
                    do {
                        try StudioCommit.publish(source, at: destination)
                        result[url] = destination
                        next[name] = n + 1
                        break
                    } catch CocoaError.fileWriteFileExists { n += 1 }
                }
            } catch { continue } // Keep failed sources in the bubble for retry.
        }
        return result
    }

    static func discard(_ url: URL) {
        // A large shelf copy can occupy the queue long enough for another
        // file to take the old path. Only trash the file the user dismissed.
        let entry = Entry(url)
        handoff.async {
            guard entry.isOriginal else { return }
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    private static let preparing = DispatchGroup()

    static func finishHandoffs() async {
        // A cancelled preparation still owns its staging directory. Once
        // those tasks return, drain copies, main-thread shelf publication
        // and any cleanup queued by the completion handler, in that order.
        await withCheckedContinuation { done in
            preparing.notify(queue: handoff) {
                DispatchQueue.main.async {
                    handoff.async { done.resume() }
                }
            }
        }
    }

    func remove(_ url: URL) {
        guard url.isFileURL, let entry = owned.removeValue(forKey: url.path) else { return }
        Self.handoff.async { entry.remove() }
    }

    func clear() {
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
        let entries = owned.values
        owned.removeAll()
        if !entries.isEmpty { Self.handoff.async { for entry in entries { entry.remove() } } }
    }

    private func perform(_ work: @escaping @Sendable (URL) async throws -> [URL]) async throws -> [URL] {
        try Task.checkCancellation()
        Self.preparing.enter()
        defer { Self.preparing.leave() }
        let id = UUID()
        let folder = root.appendingPathComponent("Notchly-Bubble-" + id.uuidString, isDirectory: true)
        let job = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let fm = FileManager.default
            try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            do {
                return try await work(folder)
            } catch {
                Self.clean(folder)
                // Partial copies are private staging files, never user-visible results.
                throw (error as? TransferPartial)?.underlying ?? error
            }
        }
        jobs[id] = job
        defer { jobs[id] = nil }
        let files = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        // clear() may have won after the worker published but before this continuation.
        guard jobs[id] != nil, !Task.isCancelled else {
            await Task.detached { Self.clean(folder) }.value
            throw CancellationError()
        }
        for file in files { owned[file.path] = Entry(file) }
        return files
    }

    private nonisolated static func validate(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil
        else { throw CocoaError(.fileWriteInvalidFileName) }
    }

    private nonisolated static func targets(_ urls: [URL], indexes: [Int], names: [URL: String], in folder: URL) throws -> [URL] {
        // Preserve exact aliases, even names containing literal template tokens.
        let renamed = Set(indexes)
        var taken = Set(urls.indices.filter { !renamed.contains($0) }.map { urls[$0].lastPathComponent.lowercased() })
        var next = [String: Int]()
        return try indexes.map { index -> URL in
            let file = urls[index]
            guard let alias = names[file] else { throw CocoaError(.fileWriteInvalidFileName) }
            try validate(alias)
            let ext = file.hasDirectoryPath || file.pathExtension.isEmpty ? "" : "." + file.pathExtension
            guard ext.isEmpty || alias.hasSuffix(ext) else { throw CocoaError(.fileWriteInvalidFileName) }
            let key = alias.lowercased()
            var candidate = alias, number = next[key] ?? 1
            while !taken.insert(candidate.lowercased()).inserted {
                try Task.checkCancellation()
                number += 1
                let suffix = " \(number)" + ext
                var base = String(alias.dropLast(ext.count))
                while !base.isEmpty && base.utf8.count + suffix.utf8.count > 255 { base.removeLast() }
                candidate = base + suffix
                try validate(candidate)
            }
            next[key] = number
            return folder.appendingPathComponent(candidate, isDirectory: file.hasDirectoryPath)
        }
    }

    private nonisolated static func materialize(_ urls: [URL], indexes: [Int], names: [URL: String], in folder: URL) async throws -> [URL] {
        let targets = try targets(urls, indexes: indexes, names: names, in: folder)
        let staging = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { clean(staging) }
        let copies = try await TransferCopies.copy(indexes.map { urls[$0] }, to: staging)
        for (copy, target) in Swift.zip(copies, targets) {
            try StudioCommit.publish(copy, at: target)
        }
        return targets
    }

    /// Only remove the item we actually created. Never recursively remove the
    /// containing directory after handoff: the receiving app might put files there.
    private struct Entry {
        let url: URL
        let identity: stat?
        init(_ url: URL) {
            self.url = url
            var info = stat()
            identity = lstat(url.path, &info) == 0 ? info : nil
        }
        var isOriginal: Bool {
            guard let identity else { return false }
            var info = stat()
            return lstat(url.path, &info) == 0 && identity.st_dev == info.st_dev &&
                   identity.st_ino == info.st_ino && identity.st_gen == info.st_gen
        }
        func remove() {
            if isOriginal { BubbleWorkspace.clean(url) }
            rmdir(url.deletingLastPathComponent().path)
        }
    }

    private nonisolated static func clean(_ url: URL) {
        let fm = FileManager.default
        do { try fm.removeItem(at: url) }
        catch {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
            // Cloned read-only folders need owner write permission for cleanup.
            lchmod(url.path, 0o700)
            if let files = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
                for case let item as URL in files {
                    if lstat(item.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { lchmod(item.path, 0o700) }
                }
            }
            try? fm.removeItem(at: url)
        }
    }
}
