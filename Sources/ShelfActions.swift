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

    static func archive(_ urls: [URL], in directory: URL, aliases: [Int: String] = [:]) async throws -> URL {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try await ShelfArchive.create(urls, in: directory, aliases: aliases)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }
}

private enum ShelfArchive {
    static func create(_ urls: [URL], in directory: URL, aliases: [Int: String]) async throws -> URL {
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
        var next = [String: Int]()
        for (index, source) in urls.enumerated() {
            try Task.checkCancellation()
            let name = aliases[index] ?? source.lastPathComponent
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                  !name.utf8.contains(0), !source.path.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
            let type = try files.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
            if type == .typeDirectory {
                var relation: FileManager.URLRelationship = .other
                try files.getRelationship(&relation, ofDirectoryAt: source, toItemAt: work)
                guard relation == .other else { throw CocoaError(.fileReadInvalidFileName) }
            } else if type != .typeRegular && type != .typeSymbolicLink {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            let entry = try availableEntry(name, in: contents, next: &next)
            // Keep links intact, clone locally and check cancellation inside large trees.
            do { try stage(source, at: entry) }
            catch let error as POSIXError where error.code == .EACCES && type == .typeDirectory {
                // Some systems apply read-only directory modes before copying children.
                // Retry with cp's deferred mode restoration only for those trees.
                cleanUp(entry)
                var leftover = stat()
                guard lstat(entry.path, &leftover) != 0, errno == ENOENT else { throw error }
                try await run("/bin/cp", ["-cRP", source.path, entry.path])
            }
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

    private static func stage(_ source: URL, at target: URL) throws {
        // Preserve links as links, clone on APFS and stop inside large
        // directory trees or streamed copies when the task is cancelled.
        guard let state = copyfile_state_alloc() else { throw POSIXError(.ENOMEM) }
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { _, stage, _, _, _, _ in
            stage == COPYFILE_ERR || Task.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        let flags = COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_NOFOLLOW | COPYFILE_RECURSIVE
        guard copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB),
                                unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0,
              copyfile(source.path, target.path, state, UInt32(flags)) == 0 else {
            let code = errno
            try Task.checkCancellation()
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private static func availableEntry(_ original: String, in contents: URL, next: inout [String: Int]) throws -> URL {
        let path = original as NSString
        let stem = path.deletingPathExtension
        let suffix = path.pathExtension.isEmpty ? "" : "." + path.pathExtension
        var number = next[original] ?? 1
        while true {
            try Task.checkCancellation()
            let name = number == 1 ? original : "\(stem) \(number)\(suffix)"
            let candidate = contents.appendingPathComponent(name, isDirectory: false)
            var info = stat()
            // Even a dangling link occupies its name. Never copy through one.
            if lstat(candidate.path, &info) != 0 {
                guard errno == ENOENT else { throw CocoaError(.fileWriteInvalidFileName) }
                next[original] = number + 1
                return candidate
            }
            number += 1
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
