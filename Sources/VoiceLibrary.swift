import Foundation

/// Record locally first. A removable destination is optional and may disappear
/// before stop. Never recreate a missing mount, replace a file or lose a take.
struct VoiceLibrary: Sendable {
    let local: URL
    let destination: URL?
    struct Result: Equatable {
        let url: URL
        let recovered: Bool
    }
    static func name(at time: Date = Date()) -> String {
        let stamp = time.ISO8601Format().replacingOccurrences(of:":",with:"-")
        return "Notchly \(stamp) \(UUID().uuidString.prefix(8)).m4a"
    }
    func newRecording() throws -> URL {
        try FileManager.default.createDirectory(at:local,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return local.appendingPathComponent(Self.name())
    }
    func finish(_ file:URL) -> Result {
        let fallback = Result(url:file,recovered:true)
        let fm = FileManager.default
        guard let destination, destination.standardizedFileURL != local.standardizedFileURL else {
            return .init(url:file,recovered:false)
        }
        guard file.deletingLastPathComponent().standardizedFileURL == local.standardizedFileURL,
              file.isFileURL, destination.isFileURL,
              let meta = try? destination.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
              meta.isDirectory == true, meta.isSymbolicLink != true,
              let source = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              source.isRegularFile == true, source.isSymbolicLink != true, (source.fileSize ?? 0) > 0
        else { return fallback }
        let final = destination.appendingPathComponent(file.lastPathComponent)
        let stage = destination.appendingPathComponent(".notchly-\(UUID().uuidString).partial")
        do {
            try fm.copyItem(at:file,to:stage)
            defer { try? fm.removeItem(at:stage) }
            guard try stage.resourceValues(forKeys:[.fileSizeKey]).fileSize == source.fileSize else { return fallback }
            try fm.moveItem(at:stage,to:final)
            guard try final.resourceValues(forKeys:[.fileSizeKey]).fileSize == source.fileSize else { return fallback }
            // Only the app's own new temporary take is removed after handoff.
            try fm.removeItem(at:file)
            return .init(url:final,recovered:false)
        } catch { return fallback }
    }
    func list(history:[URL]) -> [URL] {
        let own = (try? FileManager.default.contentsOfDirectory(at:local,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
        var seen = Set<String>()
        // Rebuild URLs to discard macOS resource caches from before a move.
        return (history + own).filter(\.isFileURL).map { URL(fileURLWithPath:$0.path,isDirectory:false) }.filter {
            $0.pathExtension.lowercased() == "m4a" && seen.insert($0.standardizedFileURL.path).inserted
                && (try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.lastPathComponent.replacingOccurrences(of:"Notchly ",with:"") >
                   $1.lastPathComponent.replacingOccurrences(of:"Notchly ",with:"") }
    }
}
