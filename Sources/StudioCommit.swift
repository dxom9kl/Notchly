import Darwin
import Foundation

/// Publish an already finished file in the same directory. FileManager's
/// moveItem can race another writer between its existence check and rename.
/// The file system itself must enforce exclusivity, including for symlinks.
/// Both callers own a deferred cleanup of the temporary file.
enum StudioCommit {
    static func publish(_ temporary:URL,at destination:URL) throws {
        guard temporary.isFileURL,destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        try Task.checkCancellation()
        let result:Int32 = temporary.withUnsafeFileSystemRepresentation { source in
            destination.withUnsafeFileSystemRepresentation { target in
                guard let source,let target else { return EINVAL }
                if renamex_np(source,target,UInt32(RENAME_EXCL)) == 0 { return 0 }
                let code = errno
                // Some external volumes support links but not exclusive rename.
                // Never fall back to a non-exclusive move.
                guard code == ENOTSUP || code == EINVAL || code == ENOSYS else { return code }
                return Darwin.link(source,target) == 0 ? 0 : errno
            }
        }
        switch result {
        case 0: return
        case EEXIST: throw CocoaError(.fileWriteFileExists)
        case ENOSPC, EDQUOT: throw CocoaError(.fileWriteOutOfSpace)
        case EACCES, EPERM: throw CocoaError(.fileWriteNoPermission)
        default: throw POSIXError(POSIXErrorCode(rawValue:result) ?? .EIO)
        }
    }
}
