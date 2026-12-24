import Darwin
import Foundation

/// Only call in a standalone OCR worker, before initializing image frameworks.
/// Keep the parent's pipe for the reply. Framework diagnostics, including
/// buffered stdout flushed by exit(), go to the worker's diagnostic stream.
enum VisionReply {
    static func open() -> FileHandle {
        let fd = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3)
        guard fd >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) == STDOUT_FILENO else { exit(1) }
        return FileHandle(fileDescriptor:fd, closeOnDealloc:true)
    }
}
