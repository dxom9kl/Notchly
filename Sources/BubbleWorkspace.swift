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
            var inputs = urls
            let indexes = urls.indices.filter { names[urls[$0]] != nil && names[urls[$0]] != urls[$0].lastPathComponent }
            let staging = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { Self.clean(staging) }
            if !indexes.isEmpty {
                let copies = try await Self.materialize(urls, indexes: indexes, names: names, in: staging)
                for (index, copy) in Swift.zip(indexes, copies) { inputs[index] = copy }
            }
            // Publish across directories, even for a case-only change such as
            // Archive.zip -> archive.zip on a case-insensitive APFS volume.
            let archive = try await ShelfActions.archive(inputs, in: staging)
            let output = directory.appendingPathComponent(name, isDirectory: false)
            try StudioCommit.publish(archive, at: output)
            return [output]
        }
        return result[0]
    }

    func owns(_ url: URL) -> Bool { url.isFileURL && owned[url.path] != nil }

    func remove(_ url: URL) {
        guard url.isFileURL else { return }
        owned.removeValue(forKey: url.path)?.remove()
    }

    func clear() {
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
        for entry in owned.values { entry.remove() }
        owned.removeAll()
    }

    private func perform(_ work: @escaping @Sendable (URL) async throws -> [URL]) async throws -> [URL] {
        try Task.checkCancellation()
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
            Self.clean(folder)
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

    private nonisolated static func materialize(_ urls: [URL], indexes: [Int], names: [URL: String], in folder: URL) async throws -> [URL] {
        // Preserve exact aliases, even names containing literal template tokens.
        let renamed = Set(indexes)
        var taken = Set(urls.indices.filter { !renamed.contains($0) }.map { urls[$0].lastPathComponent.lowercased() })
        var next = [String: Int]()
        let targets = try indexes.map { index -> URL in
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
        let identity: stat
        init(_ url: URL) {
            self.url = url
            var info = stat()
            lstat(url.path, &info)
            identity = info
        }
        func remove() {
            var info = stat()
            if lstat(url.path, &info) == 0, identity.st_dev == info.st_dev,
               identity.st_ino == info.st_ino, identity.st_gen == info.st_gen {
                BubbleWorkspace.clean(url)
            }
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
