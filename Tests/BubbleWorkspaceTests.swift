import Foundation

@main @MainActor
struct BubbleWorkspaceTests {
    static func main() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("Session", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }
        let first = base.appendingPathComponent("A.txt")
        let second = base.appendingPathComponent("Б.txt")
        let third = base.appendingPathComponent("В.txt")
        let inputs = [first, second, third]
        for (i, url) in inputs.enumerated() { try Data([UInt8(i)]).write(to: url) }
        let workspace = BubbleWorkspace(root: root)
        let unchanged = try await workspace.prepare(inputs, names: [:])
        precondition(unchanged == inputs && !fm.fileExists(atPath: root.path))
        let names = [second: "A.txt", third: "A.txt"]
        let outputs = try await workspace.prepare(inputs, names: names)
        precondition(outputs.first == first && !workspace.owns(first))
        precondition(outputs.map(\.lastPathComponent) == ["A.txt", "A 2.txt", "A 3.txt"])
        for (i, item) in outputs.enumerated() {
            let bytes = try Data(contentsOf: item)
            precondition(bytes == Data([UInt8(i)]))
        }
        try Data([42]).write(to: outputs[1])
        let original = try Data(contentsOf: second)
        precondition(original == Data([1]))
        workspace.remove(outputs[1])
        await BubbleWorkspace.finishHandoffs()
        precondition(!workspace.owns(outputs[1]) && !fm.fileExists(atPath: outputs[1].path))
        precondition(workspace.owns(outputs[2]) && fm.fileExists(atPath: outputs[2].path))
        workspace.remove(first)
        precondition(fm.fileExists(atPath: first.path))

        let lower = try await workspace.zip(inputs, names: [:], title: "archive.zip")
        let actual = try fm.contentsOfDirectory(atPath: lower.deletingLastPathComponent().path)
        precondition(actual == ["archive.zip"])
        workspace.remove(lower)
        let archive = try await workspace.zip(inputs, names: names, title: "Отчёт.zip")
        precondition(archive.lastPathComponent == "Отчёт.zip" && workspace.owns(archive))
        let contents = try fm.contentsOfDirectory(atPath: archive.deletingLastPathComponent().path)
        precondition(contents == [archive.lastPathComponent])
        let extracted = base.appendingPathComponent("Extracted", isDirectory: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, extracted.path]
        try ditto.run()
        ditto.waitUntilExit()
        precondition(ditto.terminationStatus == 0)
        for (i, item) in outputs.enumerated() {
            let bytes = try Data(contentsOf: extracted.appendingPathComponent(item.lastPathComponent))
            precondition(bytes == Data([UInt8(i)]))
        }
        let kept = archive.deletingLastPathComponent().appendingPathComponent("unrelated")
        try Data().write(to: kept)
        let other = BubbleWorkspace(root: root)
        let independent = try await other.zip([first], names: [:], title: "Отчёт")
        precondition(independent != archive && independent.lastPathComponent == archive.lastPathComponent)
        workspace.remove(independent)
        workspace.clear()
        workspace.clear()
        await BubbleWorkspace.finishHandoffs()
        precondition(!workspace.owns(archive) && !fm.fileExists(atPath: archive.path))
        precondition(!fm.fileExists(atPath: outputs[2].path))
        precondition(fm.fileExists(atPath: kept.path) && fm.fileExists(atPath: independent.path))
        other.clear()
        await BubbleWorkspace.finishHandoffs()
        precondition(!fm.fileExists(atPath: independent.path))

        for name in ["../outside.txt", ".", "", "A\0B.txt", "file:sub.txt", "wrong.png"] {
            do {
                _ = try await workspace.prepare([first], names: [first: name])
                preconditionFailure("invalid alias")
            } catch is CocoaError {}
        }
        do {
            _ = try await workspace.zip(inputs, names: [:], title: "../outside")
            preconditionFailure("invalid archive title")
        } catch is CocoaError {}
        let denied = base.appendingPathComponent("Unreadable", isDirectory: true)
        try fm.createDirectory(at: denied, withIntermediateDirectories: false)
        try Data([123]).write(to: denied.appendingPathComponent("file"))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
        if !fm.isReadableFile(atPath: denied.path) {
            let existing = try fm.contentsOfDirectory(atPath: root.path).sorted()
            do {
                _ = try await workspace.prepare([first, denied], names: [first: "ok.txt", denied: "locked"])
                preconditionFailure("incomplete alias batch")
            } catch is TransferPartial { preconditionFailure("Leaked private staging URLs") }
            catch {}
            let remaining = try fm.contentsOfDirectory(atPath: root.path).sorted()
            precondition(existing == remaining)
        }
        let literal = try await workspace.prepare([first], names: [first: "✨ {n} {name}.txt"])[0]
        precondition(literal.lastPathComponent == "✨ {n} {name}.txt")
        try fm.moveItem(at: literal, to: base.appendingPathComponent("dragged.txt"))
        try Data([99]).write(to: literal)
        workspace.clear()
        await BubbleWorkspace.finishHandoffs()
        let replacement = try Data(contentsOf: literal)
        precondition(replacement == Data([99]))

        // Queue close immediately after initiating a mixed handoff. Only published
        // copies may be acknowledged and an existing shelf item must survive.
        let temp = try await workspace.prepare([first], names: [first: "Б.txt"])[0]
        let gone = root.appendingPathComponent("missing")
        var adopted: [URL:URL] = [:]
        BubbleWorkspace.adopt([temp, gone], in: base) { adopted = $0 }
        workspace.clear()
        await BubbleWorkspace.finishHandoffs()
        precondition(adopted.count == 1 && adopted[temp]?.lastPathComponent == "Б 2.txt")
        let content = try Data(contentsOf: adopted[temp]!)
        precondition(content == Data([0]) && !fm.fileExists(atPath: temp.path))
        let cancel = Task { try await workspace.zip(inputs, names: names, title: "cancel") }
        cancel.cancel()
        do { _ = try await cancel.value; preconditionFailure("cancelled") } catch is CancellationError {}
        let before = try fm.contentsOfDirectory(atPath: root.path).sorted()
        let running = Task { try await workspace.zip(Array(repeating: first, count: 512), names: [:], title: "closing") }
        try await Task.sleep(for: .milliseconds(12))
        workspace.clear()
        do { _ = try await running.value; preconditionFailure("late zip") } catch {}
        let after = try fm.contentsOfDirectory(atPath: root.path).sorted()
        precondition(before == after)
        for (i, item) in inputs.enumerated() {
            let bytes = try Data(contentsOf: item)
            precondition(bytes == Data([UInt8(i)]))
        }
        print("PASS — bubble aliases, archive contents, collisions, close, isolated ownership, replacement and cancellation")
    }
}
