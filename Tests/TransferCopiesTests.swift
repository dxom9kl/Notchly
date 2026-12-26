import Foundation

@main
struct TransferCopiesTests {
    static func main() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Фото.2026", isDirectory: true)
        let output = root.appendingPathComponent("Copies", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: output, withIntermediateDirectories: false)
        let first = root.appendingPathComponent("звіт.txt")
        let second = folder.appendingPathComponent(first.lastPathComponent)
        let link = folder.appendingPathComponent("alias")
        let missing = root.appendingPathComponent("missing")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: second.lastPathComponent)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 12))!
        let naming = TransferNaming(pattern: "{date} {n} {name}", start: 9, date: day)
        precondition(naming.name(for: first, index: 0) == "2026-03-04 09 звіт.txt")
        precondition(naming.name(for: folder, index: 1) == "2026-03-04 10 Фото.2026")
        let hidden = root.appendingPathComponent(".env")
        precondition(naming.name(for: hidden, index: 101) == "2026-03-04 110 .env")
        let literal = root.appendingPathComponent("👩🏽‍💻{n}.tar.gz")
        precondition(naming.name(for: literal, index: 2) == "2026-03-04 11 👩🏽‍💻{n}.tar.gz")
        for pattern in ["", "  ", ".", ".."] {
            precondition(TransferNaming(pattern: pattern).name(for: first, index: 0) == first.lastPathComponent)
        }
        let unsafe = TransferNaming(pattern: "../a:b\\c\u{0}d")
        precondition(unsafe.name(for: first, index: 0) == "..-a-b-c-d.txt")

        let occupied = output.appendingPathComponent("звіт 2.txt")
        try files.createSymbolicLink(atPath: occupied.path, withDestinationPath: missing.path)
        let copies = try await TransferCopies.copy([first, second, folder, link], to: output)
        precondition(copies.map(\.lastPathComponent) == ["звіт.txt", "звіт 3.txt", "Фото.2026", "alias"])
        func verify(_ file: URL, _ value: String) throws {
            let data = try Data(contentsOf: file)
            precondition(data == Data(value.utf8))
        }
        try verify(copies[0], "one")
        try verify(copies[1], "two")
        try verify(copies[2].appendingPathComponent(second.lastPathComponent), "two")
        for url in [copies[3], copies[2].appendingPathComponent("alias")] {
            let path = try files.destinationOfSymbolicLink(atPath: url.path)
            precondition(path == second.lastPathComponent)
        }
        let untouched = try files.destinationOfSymbolicLink(atPath: occupied.path)
        precondition(untouched == missing.path && !files.fileExists(atPath: missing.path))

        let renamed = try await TransferCopies.copy([second, first], to: output, naming: naming)
        precondition(renamed.map(\.lastPathComponent) == ["2026-03-04 09 звіт.txt", "2026-03-04 10 звіт.txt"])
        try verify(renamed[0], "two")
        try verify(renamed[1], "one")
        let long = TransferNaming(pattern: String(repeating: "🚀", count: 100))
        let trimmed = try await TransferCopies.copy([first, second], to: output, naming: long)
        precondition(trimmed.allSatisfy { $0.lastPathComponent.utf8.count <= 255 && $0.pathExtension == "txt" })
        precondition(trimmed[1].lastPathComponent.hasSuffix(" 2.txt"))

        async let a = TransferCopies.copy([first], to: root)
        async let b = TransferCopies.copy([second], to: root)
        let names = try await [a[0].lastPathComponent, b[0].lastPathComponent]
        precondition(Set(names) == ["звіт 2.txt", "звіт 3.txt"])
        try verify(first, "one")
        try verify(second, "two")

        let alias = root.appendingPathComponent("aliasFolder")
        try files.createSymbolicLink(at: alias, withDestinationURL: folder)
        let before = try files.contentsOfDirectory(atPath: output.path).sorted()
        for (sources, target) in [([], output), ([first, missing], output), ([folder], alias),
                                   ([root], output), ([first], second), ([URL(string: "https://example.com")!], output)] {
            do {
                _ = try await TransferCopies.copy(sources, to: target)
                preconditionFailure("Accepted invalid copy")
            } catch is TransferPartial { preconditionFailure("Published before validating the entire batch") }
            catch {}
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TransferCopies.copy([first], to: output)
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Published cancelled copy")
        } catch is CancellationError {}
        let after = try files.contentsOfDirectory(atPath: output.path).sorted()
        precondition(before == after)

        // A directory can be stat'ed during preflight yet fail to open when
        // its turn comes. The first copy must still be reported and usable.
        let denied = root.appendingPathComponent("Unreadable", isDirectory: true)
        try files.createDirectory(at: denied, withIntermediateDirectories: false)
        try Data("inside".utf8).write(to: denied.appendingPathComponent("file"))
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
        if !files.isReadableFile(atPath: denied.path) {
            do {
                _ = try await TransferCopies.copy([first, denied], to: output)
                preconditionFailure("Published an incomplete folder")
            } catch let partial as TransferPartial {
                precondition(partial.completed.count == 1)
                try verify(partial.completed[0], "one")
                precondition(!files.fileExists(atPath: output.appendingPathComponent("Unreadable").path))
            }
        }
        print("PASS — transfer copies, naming, links, folders, concurrent conflicts and cancellation")
    }
}
