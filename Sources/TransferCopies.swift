import Darwin
import Foundation

struct TransferNaming: Equatable, Sendable {
    var pattern = "{name}"
    var start = 1
    var date = Date()

    func name(for source: URL, index: Int) -> String {
        let suffix = source.hasDirectoryPath || source.pathExtension.isEmpty ? "" : "." + source.pathExtension
        let stem = String(source.lastPathComponent.dropLast(suffix.count))
        let offset = max(0, index)
        let number = min(max(0, start), Int.max - offset) + offset
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        // Insert the original name last. Tokens in the filename are literal text.
        let unsafe = CharacterSet(charactersIn: "/:\\").union(CharacterSet(charactersIn: "\u{0}"..."\u{1F}"))
        let text = pattern.replacingOccurrences(of: "{date}", with: day)
            .replacingOccurrences(of: "{n}", with: String(format: "%02lld", number))
            .replacingOccurrences(of: "{name}", with: stem)
            .components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = text.isEmpty || text == "." || text == ".." ? stem : text
        return Self.fit(base, suffix: suffix)
    }

    fileprivate static func fit(_ base: String, suffix: String) -> String {
        // Leave space for the extension and any collision number. Cut only
        // between whole characters, even for decomposed accents and emoji.
        var remaining = 255 - suffix.utf8.count
        let prefix = base.prefix { character in
            remaining -= character.utf8.count
            return remaining >= 0
        }
        return (prefix.isEmpty ? "_" : String(prefix)) + suffix
    }
}

struct TransferPartial: Error {
    let completed: [URL]
    let underlying: Error
}

enum TransferCopies {
    static func copy(_ urls: [URL], to folder: URL, naming: TransferNaming? = nil) async throws -> [URL] {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try perform(urls, to: folder, naming: naming)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    private static func perform(_ urls: [URL], to folder: URL, naming: TransferNaming?) throws -> [URL] {
        let files = FileManager.default
        guard !urls.isEmpty, folder.isFileURL, !folder.path.utf8.contains(0) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let destination = folder.resolvingSymlinksInPath()
        guard try destination.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: work) }

        // Check the entire selection before publishing any files. Neither the
        // destination nor our private staging area may live inside a source.
        let sources = try urls.map { url -> URL in
            try Task.checkCancellation()
            let name = url.lastPathComponent
            guard url.isFileURL, !url.path.utf8.contains(0), !name.isEmpty,
                  name != ".", name != "..", !name.contains("/") else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            let type = try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            if type == .typeDirectory {
                for target in [destination, work] {
                    var relation: FileManager.URLRelationship = .other
                    try files.getRelationship(&relation, ofDirectoryAt: url.resolvingSymlinksInPath(), toItemAt: target)
                    guard relation == .other else { throw CocoaError(.fileWriteInvalidFileName) }
                }
            } else if type != .typeRegular && type != .typeSymbolicLink {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            return URL(fileURLWithPath: url.path, isDirectory: type == .typeDirectory)
        }

        var completed = [URL]()
        var nextNumber = [String: Int]()
        do {
            for (index, source) in sources.enumerated() {
                try Task.checkCancellation()
                let staged = work.appendingPathComponent(String(index), isDirectory: false)
                try stage(source, at: staged)
                let name = naming?.name(for: source, index: index) ?? source.lastPathComponent
                let suffix = source.hasDirectoryPath || source.pathExtension.isEmpty ? "" : "." + source.pathExtension
                let stem = String(name.dropLast(suffix.count))
                var number = nextNumber[name] ?? 1
                while true {
                    let candidate = number == 1 ? name : TransferNaming.fit(stem, suffix: " \(number)" + suffix)
                    let output = destination.appendingPathComponent(candidate, isDirectory: source.hasDirectoryPath)
                    do {
                        try StudioCommit.publish(staged, at: output)
                        completed.append(output)
                        nextNumber[name] = number + 1
                        break
                    } catch CocoaError.fileWriteFileExists { number += 1 }
                }
            }
            return completed
        } catch {
            guard !completed.isEmpty else { throw error }
            throw TransferPartial(completed: completed, underlying: error)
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
}
