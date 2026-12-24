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
        try Task.checkCancellation()
        do { try process.run() } catch { throw RecipeIssue.command }
        let begin = ProcessInfo.processInfo.systemUptime
        var bytes = Data(),buffer = [UInt8](repeating:0,count:8192)
        func drain() throws {
            while true {
                let amount = buffer.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,$0.count) }
                if amount <= 0 { break }
                guard bytes.count+amount <= WidgetPacket.cap else { throw RecipeIssue.invalidOutput }
                bytes.append(contentsOf:buffer.prefix(amount))
            }
        }
        do {
            while process.isRunning {
                try Task.checkCancellation()
                try drain()
                guard ProcessInfo.processInfo.systemUptime-begin < widget.recipe.limit else { throw RecipeIssue.timeout }
                try await Task.sleep(for:.milliseconds(55),tolerance:.milliseconds(20))
            }
            try drain()
            guard process.terminationStatus == 0 else { throw RecipeIssue.command }
            return try WidgetPacket(bytes)
        } catch {
            if process.isRunning {
                process.terminate()
                let until = ProcessInfo.processInfo.systemUptime+0.35
                while process.isRunning && ProcessInfo.processInfo.systemUptime < until { usleep(20000) }
                if process.isRunning { kill(process.processIdentifier,SIGKILL) }
                process.waitUntilExit()
            }
            throw error
        }
    }
}
