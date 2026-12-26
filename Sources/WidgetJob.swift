import Foundation
import Darwin

/// An approved command is a path inside the reviewed copy, not a shell
/// expression. Script output goes to a bounded pipe. Diagnostics never copy
/// stderr, the user's environment, or the command's response.
enum WidgetJob {
    static func execute(_ widget:WidgetFiles,approved:String?) async throws -> WidgetPacket {
        guard widget.digest == approved else { throw RecipeIssue.notAllowed }
        guard let program = widget.recipe.executable else { throw RecipeIssue.invalid }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchlyWidget-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        try widget.unpack(at:folder)
        let process = Process(),pipe = Pipe()
        process.currentDirectoryURL = folder
        process.executableURL = folder.appendingPathComponent(program)
        process.environment = ["HOME":NSHomeDirectory(),"LANG":"en_US.UTF-8","PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        process.qualityOfService = .utility
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd,F_SETFL,fcntl(fd,F_GETFL) | O_NONBLOCK) != -1 else { throw RecipeIssue.command }
        let output = Output(process,handle:pipe.fileHandleForReading)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let bytes = try await output.run(limit:widget.recipe.limit)
            try Task.checkCancellation()
            return try WidgetPacket(bytes)
        } onCancel:{ output.cancel() }
    }

    /// Process termination, readable bytes, timeout and cancellation are
    /// serialized on one queue. Nothing polls an idle command or blocks an
    /// executor waiting for exit. The process retains the pipe until exit.
    private final class Output: @unchecked Sendable {
        private let queue = DispatchQueue(label:"Notchly.WidgetOutput",qos:.utility)
        private let process:Process
        private let handle:FileHandle
        private var result:CheckedContinuation<Data,Error>?
        private var failure:Error?
        private var reader:DispatchSourceRead?
        private var timer:DispatchSourceTimer?
        private var bytes = Data()
        private var buffer = [UInt8](repeating:0,count:8192)

        init(_ process:Process,handle:FileHandle) {
            self.process = process
            self.handle = handle
        }
        func run(limit:TimeInterval) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    if let failure { continuation.resume(throwing:failure);return }
                    result = continuation
                    process.terminationHandler = { [self] _ in queue.async { self.finish() } }
                    do { try process.run() } catch {
                        process.terminationHandler = nil
                        result = nil
                        continuation.resume(throwing:RecipeIssue.command)
                        return
                    }
                    let source = DispatchSource.makeReadSource(fileDescriptor:handle.fileDescriptor,queue:queue)
                    // Keep the descriptor alive until Dispatch releases it, even
                    // if the awaiting task returns immediately after exit.
                    source.setCancelHandler { [handle] in withExtendedLifetime(handle) {} }
                    source.setEventHandler { [weak self] in self?.drain() }
                    reader = source
                    source.activate()
                    let deadline = DispatchSource.makeTimerSource(queue:queue)
                    deadline.schedule(deadline:.now()+limit)
                    deadline.setEventHandler { [weak self] in
                        guard let self,self.process.isRunning else { return }
                        self.fail(RecipeIssue.timeout)
                    }
                    timer = deadline
                    deadline.activate()
                }
            }
        }
        func cancel() {
            queue.async { self.fail(CancellationError()) }
        }
        private func drain() {
            guard failure == nil,result != nil else { return }
            let fd = handle.fileDescriptor
            while true {
                let amount = buffer.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,$0.count) }
                if amount == 0 { reader?.cancel();return }
                if amount < 0 {
                    if errno == EINTR { continue }
                    if errno != EAGAIN { fail(RecipeIssue.command) }
                    return
                }
                guard bytes.count+amount <= WidgetPacket.cap else { fail(RecipeIssue.invalidOutput);return }
                bytes.append(contentsOf:buffer.prefix(amount))
            }
        }
        private func fail(_ error:Error) {
            guard failure == nil else { return }
            failure = error
            reader?.cancel()
            timer?.cancel()
            guard result != nil,process.isRunning else { return }
            process.terminate()
            queue.asyncAfter(deadline:.now()+0.35) { [weak self] in
                if let self,self.result != nil,self.process.isRunning { kill(self.process.processIdentifier,SIGKILL) }
            }
        }
        private func finish() {
            guard let result else { return }
            process.terminationHandler = nil
            reader?.cancel()
            timer?.cancel()
            // A short-lived process can exit before its first read event.
            drain()
            self.result = nil
            if let failure { result.resume(throwing:failure) }
            else if process.terminationStatus != 0 { result.resume(throwing:RecipeIssue.command) }
            else { result.resume(returning:bytes) }
        }
    }
}
