import AppKit
import Darwin

@MainActor
enum ShelfActions {
    static func copyPaths(_ urls: [URL], to board: NSPasteboard = .general) -> Bool {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
        let paths = urls.map(\.path).joined(separator: "\n")
        board.clearContents()
        return board.setString(paths, forType: .string)
    }

    /// Only ask for metadata. Never walk folders, follow links or open cloud files
    /// just to display a size. A partial sum would misrepresent the selection.
    nonisolated static func totalBytes(_ urls: [URL]) async -> Int64? {
        guard !urls.isEmpty else { return nil }
        var total: Int64 = 0
        for url in urls {
            var info = stat()
            guard !Task.isCancelled, url.isFileURL, lstat(url.path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0,
                  info.st_size <= Int64.max - total else { return nil }
            total += info.st_size
        }
        return total
    }

    static func archive(_ urls: [URL], in directory: URL) async throws -> URL {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try await ShelfArchive.create(urls, in: directory)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }
}

private enum ShelfArchive {
    static func create(_ urls: [URL], in directory: URL) async throws -> URL {
        guard let first = urls.first, directory.isFileURL, !directory.path.utf8.contains(0),
              urls.allSatisfy(\.isFileURL) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let files = FileManager.default
        // Private workspace on the destination volume for an exclusive, atomic publish.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: directory, create: true)
        defer { cleanUp(work) }
        let contents = work.appendingPathComponent("Contents", isDirectory: true)
        try files.createDirectory(at: contents, withIntermediateDirectories: false)
        for source in urls {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                  !source.path.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
            let type = try files.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
            if type == .typeDirectory {
                var relation: FileManager.URLRelationship = .other
                try files.getRelationship(&relation, ofDirectoryAt: source, toItemAt: work)
                guard relation == .other else { throw CocoaError(.fileReadInvalidFileName) }
            } else if type != .typeRegular && type != .typeSymbolicLink {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            // Clone on APFS where possible. -P preserves even top-level symlinks,
            // which ditto would otherwise dereference when passed as a source.
            let entry = try availableEntry(for: source, in: contents)
            try await run("/bin/cp", ["-cRP", source.path, entry.path])
        }
        let zip = work.appendingPathComponent("Result.zip", isDirectory: false)
        try await run("/usr/bin/ditto", ["-c", "-k", "--norsrc", contents.path, zip.path])

        let stem = urls.count == 1 && !first.lastPathComponent.hasPrefix(".")
            && first.lastPathComponent.utf8.count < 240 ? first.lastPathComponent : "Archive"
        var number = 1
        while true {
            let name = number == 1 ? "\(stem).zip" : "\(stem) \(number).zip"
            let destination = directory.appendingPathComponent(name, isDirectory: false)
            do {
                try StudioCommit.publish(zip, at: destination)
                return destination
            } catch CocoaError.fileWriteFileExists { number += 1 }
        }
    }

    private static func cleanUp(_ work: URL) {
        let files = FileManager.default
        do { try files.removeItem(at: work) }
        catch {
            // Cloned folders can be read-only. Only relax permissions on private
            // staged copies, without following links back to the originals.
            if let entries = files.enumerator(at: work, includingPropertiesForKeys: nil) {
                for case let entry as URL in entries {
                    var info = stat()
                    guard lstat(entry.path, &info) == 0 else { continue }
                    if info.st_flags & UInt32(UF_IMMUTABLE) != 0 { lchflags(entry.path, 0) }
                    if info.st_mode & S_IFMT == S_IFDIR { lchmod(entry.path, 0o700) }
                }
            }
            try? files.removeItem(at: work)
        }
    }

    private static func availableEntry(for source: URL, in contents: URL) throws -> URL {
        var name = source.lastPathComponent, number = 1
        let stem = source.deletingPathExtension().lastPathComponent
        let suffix = source.pathExtension.isEmpty ? "" : "." + source.pathExtension
        while true {
            try Task.checkCancellation()
            let candidate = contents.appendingPathComponent(name, isDirectory: false)
            var info = stat()
            // Even a dangling link occupies its name. Never copy through one.
            if lstat(candidate.path, &info) != 0 {
                guard errno == ENOENT else { throw CocoaError(.fileWriteInvalidFileName) }
                return candidate
            }
            number += 1
            name = "\(stem) \(number)\(suffix)"
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in done.resume() }
                do { try process.run() }
                catch { done.resume(throwing: error); return }
                if Task.isCancelled && process.isRunning { process.terminate() }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
