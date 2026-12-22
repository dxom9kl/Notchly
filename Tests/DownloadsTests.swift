import Foundation

@main
@MainActor
struct DownloadsTests {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchlyTests." + UUID().uuidString, isDirectory: true)

    static func main() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        namesFiles()
        try followsDownloads()
        print("PASS — names of unfinished files, progress, finished and cancelled downloads, one message for a file")
    }

    static func wait(_ seconds: Double = 10, until done: () -> Bool = { false }) -> Bool {
        let end = Date() + seconds
        while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.005) }
        return done()
    }

    static func namesFiles() {
        for ending in ["crdownload", "download", "part", "opdownload", "PART"] {
            precondition(Downloads.finalURL(folder.appendingPathComponent("film.mov." + ending)).lastPathComponent == "film.mov")
        }
        for name in ["film.mov", "notes", "party", "archive.tar.gz"] {
            precondition(Downloads.finalURL(folder.appendingPathComponent(name)).lastPathComponent == name)
        }
        var item = Downloads.Item(id: 1, url: folder.appendingPathComponent("film.mov.crdownload"), done: 250, total: 1000)
        precondition(item.name == "film.mov" && item.share == 0.25 && item.seconds == nil)
        item.speed = 50
        precondition(item.seconds == 15)
        item.total = 0
        precondition(item.share == nil && item.seconds == nil)
    }

    /// Plays the part of a browser.
    static func progress(_ name: String, of total: Int64 = 1000, _ kind: Progress.FileOperationKind = .downloading) -> Progress {
        let progress = Progress(parent: nil, userInfo: [.fileURLKey: folder.appendingPathComponent(name), .fileOperationKindKey: kind])
        progress.kind = .file
        progress.totalUnitCount = total
        return progress
    }

    static func followsDownloads() throws {
        let downloads = Downloads(folders: [], pace: 0.02)
        var files: [Downloads.File] = []
        // A real download on this Mac must not disturb the test.
        downloads.finished = { if $0.url.path.hasPrefix(folder.path) { files.append($0) } }
        downloads.enabled = true

        let film = progress("film.mov.crdownload"), song = progress("song.mp3.part")
        let copy = progress("copy.zip", .copying), stream = progress("stream.bin.crdownload", of: -1)
        let filmID = downloads.follow(film), songID = downloads.follow(song)
        downloads.follow(copy)
        film.completedUnitCount = 250
        song.completedUnitCount = 750
        precondition(wait { downloads.items.map(\.done) == [250, 750] })
        precondition(downloads.items.map(\.name) == ["film.mov", "song.mp3"] && downloads.share == 0.5)
        // Without a size only the received part is known.
        let streamID = downloads.follow(stream)
        stream.completedUnitCount = 70
        precondition(wait { downloads.items.last?.done == 70 } && downloads.items.count == 3)
        precondition(downloads.items.last?.share == nil && downloads.share == 0.5)

        // The file has got its final name, then the progress ends and the browser tells about the file.
        let url = folder.appendingPathComponent("film.mov")
        try Data(count: 1000).write(to: url)
        film.completedUnitCount = 1000
        downloads.end(filmID)
        precondition(downloads.items.count == 2)
        precondition(wait { files == [Downloads.File(url: url, size: 1000)] })
        downloads.arrived(url)
        precondition(files.count == 1)

        // Neither a cancelled nor an interrupted download has a file to show.
        try Data(count: 10).write(to: folder.appendingPathComponent("song.mp3"))
        downloads.cancel(downloads.items[0])
        precondition(song.isCancelled)
        song.completedUnitCount = 1000
        downloads.end(songID)
        downloads.end(streamID)
        downloads.end(streamID)
        downloads.arrived(folder.appendingPathComponent("nothing.txt"))
        _ = wait(0.2)
        precondition(downloads.items.isEmpty && downloads.share == nil && files.count == 1)

        downloads.follow(progress("late.zip.crdownload"))
        precondition(wait { downloads.items.count == 1 })
        downloads.enabled = false
        downloads.arrived(folder.appendingPathComponent("song.mp3"))
        precondition(downloads.items.isEmpty && files.count == 1)
    }
}
