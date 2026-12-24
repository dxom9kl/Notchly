import Foundation

/// Read only a single bit from Finder's combined trash, which includes
/// attached volumes. No walk of ~/.Trash, volume roots or iCloud files.
@MainActor
final class TrashWatch {
    enum Status:Equatable,Sendable { case full,empty,unavailable }
    typealias Read = @Sendable () async -> Status
    private let status:Read
    private let changed:(Status)->Void
    private var job:Task<Void,Never>?
    private var next:TimeInterval = 0
    private var paused = false
    private(set) var enabled = false

    init(read:@escaping Read = { await TrashWatch.finder() },changed:@escaping (Status)->Void) {
        status = read
        self.changed = changed
    }
    func use(_ requested:Bool) {
        guard enabled != requested else { return }
        enabled = requested
        job?.cancel();job = nil
        if enabled { check() }
    }
    func check(retry:Bool = false) {
        guard enabled,job == nil,
              retry || (!paused && ProcessInfo.processInfo.systemUptime >= next) else { return }
        let perform = status
        job = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await perform()
            guard !Task.isCancelled,let self,enabled else { return }
            job = nil
            paused = result == .unavailable
            next = ProcessInfo.processInfo.systemUptime + 12
            changed(result)
        }
    }
    /// Explicit actions are authoritative over an in-flight query.
    func record(full:Bool) {
        // Without the status nobody would notice when the Finder empties it.
        guard enabled else { return }
        job?.cancel()
        job = nil
        next = ProcessInfo.processInfo.systemUptime + 1
        changed(full ? .full:.empty)
    }
    nonisolated static func parse(_ bytes:Data,success:Bool) -> Status {
        guard success else { return .unavailable }
        switch String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) {
        case "true": return .full
        case "false": return .empty
        default: return .unavailable
        }
    }

    private nonisolated static func finder() async -> Status {
        await Task.detached(priority:.utility) {
            // A fixed event with no user input and no information about
            // individual files. Don't launch Finder if it was closed.
            let source = """
            with timeout of 3 seconds
                if application id "com.apple.finder" is running then
                    tell application id "com.apple.finder" to return (count of items of trash) > 0
                end if
            end timeout
            """
            let pipe = Pipe(),process = Process()
            process.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
            process.arguments = ["-e",source]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return Status.unavailable }
            process.waitUntilExit()
            let result = pipe.fileHandleForReading.readDataToEndOfFile()
            return Self.parse(result,success:process.terminationStatus == 0)
        }.value
    }
}
