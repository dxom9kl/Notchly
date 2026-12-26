import Foundation

@main
@MainActor
struct DownloadsTests {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchlyTests." + UUID().uuidString, isDirectory: true)

    static func main() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        namesFiles()
        try firstProgress()
        try followsDownloads()
        try separatesCloudTransfers()
        stopsSamplingHydration()
        print("PASS — immediate browser progress, delayed files, iCloud hydration, rename, cancellation and one message per file")
    }

    static func stopsSamplingHydration() {
        let downloads = Downloads(folders: [], pace: 12) { url in
            url.pathExtension == "crdownload" ? .local : .fetching
        }
        downloads.enabled = true
        defer { downloads.enabled = false }
        let cloud = progress("hydrating.pdf")
        let cloudID = downloads.follow(cloud)
        precondition(wait(1) { !downloads.sampling })
        precondition(downloads.items.isEmpty && !cloud.isCancelled)
        let id = downloads.follow(progress("restart.crdownload"))
        precondition(wait(1) { downloads.items.first?.id == id })
        downloads.end(cloudID)
        precondition(downloads.sampling && downloads.items.first?.id == id)
        downloads.end(id)
        precondition(!downloads.sampling && downloads.items.isEmpty)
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

    static func firstProgress() throws {
        let started = DispatchGroup(), release = DispatchSemaphore(value: 0)
        started.enter()
        // Stretch the normal sampling interval to three seconds. The first
        // update must not wait for a tick or a blocked File Provider.
        let downloads = Downloads(folders: [], pace: 12) { url in
            if url.lastPathComponent == "slow.pdf" {
                started.leave()
                _ = release.wait(timeout: .now() + 6)
                return .fetching
            }
            return url.lastPathComponent == "cloud.crdownload" ? .fetching : .local
        }
        downloads.enabled = true
        defer { release.signal(); downloads.enabled = false }
        let slow = downloads.follow(progress("slow.pdf"))
        precondition(wait(1) { started.wait(timeout: .now()) == .success })
        let first = progress("Unconfirmed 12345.crdownload")
        first.completedUnitCount = 32
        downloads.follow(progress("cloud.crdownload"))
        let id = downloads.follow(first)
        precondition(wait(1) { downloads.items.first?.id == id })
        precondition(downloads.items.count == 1 && downloads.items[0].done == 32)
        downloads.end(id)
        downloads.end(slow)
        release.signal()
        downloads.follow(progress("cancelled.crdownload"))
        downloads.enabled = false
        _ = wait(0.06)
        precondition(downloads.items.isEmpty)

        // A final filename that is still absent after the original three
        // retries becomes eligible while the transfer is running.
        let late = Downloads(folders: [], pace: 0.02)
        late.enabled = true
        defer { late.enabled = false }
        let file = progress("late.txt")
        let lateID = late.follow(file)
        _ = wait(0.30)
        precondition(late.items.isEmpty)
        try Data(count: 12).write(to: folder.appendingPathComponent("late.txt"))
        file.completedUnitCount = 12
        precondition(wait(2) { late.items.first?.done == 12 })
        late.end(lateID)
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

    /// A browser can write into the very same synced folder that Finder is hydrating.
    static func separatesCloudTransfers() throws {
        let downloads = Downloads(folders: [], pace: 0.04) { url in
            switch url.lastPathComponent {
            case "remote.pdf", "old.part": return .fetching
            case "web.pdf": return .browser
            default: return .synced
            }
        }
        var files: [String] = []
        downloads.finished = { if $0.url.deletingLastPathComponent() == folder { files.append($0.url.lastPathComponent) } }
        downloads.enabled = true
        defer { downloads.enabled = false }
        for name in ["local.zip", "photo.jpeg", "remote.pdf", "older.md", ".x.icloud", "web.pdf", "old"] {
            try Data(count: 1000).write(to: folder.appendingPathComponent(name))
        }
        let cloud = progress("remote.pdf"), chrome = progress("local.zip.crdownload"), safari = progress("photo.jpeg.download")
        let synced = progress("older.md"), partial = progress("old.part"), web = progress("web.pdf")
        let cloudID = downloads.follow(cloud), chromeID = downloads.follow(chrome), safariID = downloads.follow(safari)
        let syncedID = downloads.follow(synced), partialID = downloads.follow(partial)
        cloud.completedUnitCount = 999
        chrome.completedUnitCount = 100
        safari.completedUnitCount = 500
        precondition(wait { downloads.items.map(\.name) == ["local.zip", "photo.jpeg"] })
        precondition(downloads.share == 0.3)
        chrome.fileURL = folder.appendingPathComponent("local.zip")
        precondition(wait { downloads.items.first?.url.lastPathComponent == "local.zip" })
        for name in ["remote.pdf", "older.md", ".x.icloud", "local.zip", "web.pdf"] {
            downloads.arrived(folder.appendingPathComponent(name))
        }
        let webID = downloads.follow(web)
        precondition(wait { downloads.items.count == 3 })
        for (value, id) in [(cloud, cloudID), (chrome, chromeID), (safari, safariID), (synced, syncedID),
                            (partial, partialID), (web, webID)] {
            value.completedUnitCount = 1000
            downloads.end(id)
        }
        _ = wait(0.2)
        precondition(downloads.items.isEmpty && files.sorted() == ["local.zip", "photo.jpeg", "web.pdf"])
        precondition(!cloud.isCancelled && !synced.isCancelled)
        let unknown = progress("unknown.zip.download", of: -1)
        let unknownID = downloads.follow(unknown)
        let final = folder.appendingPathComponent("unknown.zip")
        try Data(count: 12).write(to: final)
        downloads.end(unknownID)
        downloads.arrived(final)
        precondition(wait { files.last == "unknown.zip" })
        // An unfinished iCloud placeholder must never pass, even on a local volume.
        precondition(!DownloadOrigin.local.allows(folder.appendingPathComponent(".x.icloud"), fromBrowser: true))
        precondition(!DownloadOrigin.fetching.allows(folder.appendingPathComponent("old.part"), fromBrowser: true))
        precondition(DownloadOrigin.inspect(folder.appendingPathComponent("older.md")) == .local)
        precondition(DownloadOrigin.inspect(folder.appendingPathComponent("absent.txt")) == .missing)
    }
}
