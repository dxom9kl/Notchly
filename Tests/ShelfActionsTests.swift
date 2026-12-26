import AppKit

@main
@MainActor
struct ShelfActionsTests {
    static func main() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let board = NSPasteboard(name: .init("NotchlyTests." + UUID().uuidString))
        defer { board.releaseGlobally() }

        let folder = root.appendingPathComponent("Папка", isDirectory: true)
        let subfolder = folder.appendingPathComponent("nested", isDirectory: true)
        try files.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("-my file.txt")
        let second = subfolder.appendingPathComponent(first.lastPathComponent)
        let link = root.appendingPathComponent("link")
        let nestedLink = subfolder.appendingPathComponent("alias")
        let missing = root.appendingPathComponent("missing")
        let web = URL(string: "https://example.com")!
        try Data("one".utf8).write(to: first)
        try Data("two!".utf8).write(to: second)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: "Папка")
        try files.createSymbolicLink(atPath: nestedLink.path, withDestinationPath: second.lastPathComponent)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: subfolder.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: subfolder.path) }

        precondition(ShelfActions.copyPaths([second, first], to: board))
        precondition(!ShelfActions.copyPaths([], to: board))
        precondition(!ShelfActions.copyPaths([first, web], to: board))
        precondition(board.string(forType: .string) == "\(second.path)\n\(first.path)")
        let total = await ShelfActions.totalBytes([first, second])
        precondition(total == 7)
        for other in [folder, link, nestedLink, missing, web] {
            let partial = await ShelfActions.totalBytes([first, other])
            precondition(partial == nil)
        }

        let existing = root.appendingPathComponent("Archive.zip")
        let occupied = root.appendingPathComponent("Archive 2.zip")
        try Data("keep".utf8).write(to: existing)
        try files.createSymbolicLink(atPath: occupied.path, withDestinationPath: "missing")
        let zip = try await ShelfActions.archive([first, second, folder, link], in: root)
        precondition(zip.lastPathComponent == "Archive 3.zip")
        let output = root.appendingPathComponent("unzipped", isDirectory: true)
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-x", "-k", zip.path, output.path]
        try unpack.run()
        unpack.waitUntilExit()
        precondition(unpack.terminationStatus == 0)
        func verify(_ file: URL, _ value: String) throws {
            let data = try Data(contentsOf: file)
            precondition(data == Data(value.utf8))
        }
        try verify(existing, "keep")
        try verify(first, "one")
        try verify(second, "two!")
        try verify(output.appendingPathComponent("-my file.txt"), "one")
        try verify(output.appendingPathComponent("-my file 2.txt"), "two!")
        try verify(output.appendingPathComponent("Папка/nested/-my file.txt"), "two!")
        for (url, expected) in [(output.appendingPathComponent("link"), "Папка"),
                                (output.appendingPathComponent("Папка/nested/alias"), second.lastPathComponent),
                                (occupied, "missing")] {
            let target = try files.destinationOfSymbolicLink(atPath: url.path)
            precondition(target == expected)
        }
        let permissions = try files.attributesOfItem(atPath: subfolder.path)[.posixPermissions] as? Int
        precondition(permissions == 0o555)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: output.appendingPathComponent("Папка/nested").path)
        precondition(!files.fileExists(atPath: missing.path))

        async let a = ShelfActions.archive([first], in: root)
        async let b = ShelfActions.archive([first], in: root)
        let names = try await [a.lastPathComponent, b.lastPathComponent]
        precondition(Set(names) == ["-my file.txt.zip", "-my file.txt 2.zip"])
        let before = try files.contentsOfDirectory(atPath: root.path).sorted()
        for invalid in [[], [first, missing], [web]] {
            do {
                _ = try await ShelfActions.archive(invalid, in: root)
                preconditionFailure("Invalid input produced a ZIP")
            } catch {}
        }
        let cancelled = Task { try await ShelfActions.archive([first], in: root) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            preconditionFailure("Published a cancelled ZIP")
        } catch is CancellationError {}
        let after = try files.contentsOfDirectory(atPath: root.path).sorted()
        precondition(after == before)
        print("PASS — shelf paths, file sizes, ZIP contents, links, name collisions and cancellation")
    }
}
