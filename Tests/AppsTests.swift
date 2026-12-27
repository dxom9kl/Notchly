import AppKit

@main
@MainActor
struct AppsTests {
    static func main() {
        findsApps()
        readsTheFolders()
        print("PASS — app search, chosen apps first and the installed apps")
    }

    static func findsApps() {
        let apps = ["Calendar", "Keynote", "Notes", "Photo Booth"].map { AppCatalog.Entry(id: "/Applications/\($0).app", name: $0) }
            + [AppCatalog.Entry(id: "/System/Applications/Weather.app", name: "Погода")]
        func search(_ text: String, first: [String] = []) -> [String] { AppCatalog.search(apps, text, first: first).map(\.name) }
        precondition(search("") == apps.map(\.name))
        precondition(search(" ", first: ["/Applications/Photo Booth.app", "/Applications/Gone.app", "/Applications/Calendar.app"])
                     == ["Photo Booth", "Calendar", "Keynote", "Notes", "Погода"])
        // What starts with the typed letters comes first, whatever is on Home.
        precondition(search("no", first: ["/Applications/Keynote.app"]) == ["Notes", "Keynote"])
        precondition(search(" BOOTH ") == ["Photo Booth"] && search("пог") == ["Погода"])
        // The name of the file is often English.
        precondition(search("weather") == ["Погода"] && search("xyz").isEmpty)
    }

    static func readsTheFolders() {
        // Each icon waits for the brush, so the test decides how many are ready.
        let brush = DispatchSemaphore(value: 0), notes = "/System/Applications/Notes.app"
        let elsewhere = "/System/Library/CoreServices/Dock.app", missing = "/Applications/Missing.app"
        let catalog = AppCatalog { _ in
            brush.wait()
            return NSImage(size: NSSize(width: 48, height: 48))
        }
        func wait(until done: () -> Bool) {
            let end = Date() + 60
            while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.01) }
            precondition(done())
        }

        let shortcuts = AppCatalog { _ in NSImage(size: NSSize(width: 48, height: 48)) }
        shortcuts.prepareHome([notes,notes,missing])
        wait { shortcuts.icons[notes] != nil }
        precondition(!shortcuts.scanned && shortcuts.entries.isEmpty && shortcuts.icons.count == 1)
        catalog.prepare([notes, elsewhere, missing])
        wait { catalog.scanned }
        let paths = catalog.entries.map(\.id)
        for path in ["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app", notes] { precondition(paths.contains(path)) }
        precondition(Set(paths).count == paths.count && catalog.entries.allSatisfy { !$0.name.isEmpty && !$0.name.hasSuffix(".app") })

        // The list doesn't wait for the icons, and the chosen apps get theirs first.
        precondition(catalog.icons.isEmpty)
        for _ in 0..<7 { brush.signal() }
        wait { !catalog.icons.isEmpty }
        precondition(catalog.icons.count == 7 && catalog.icons[notes] != nil && catalog.icons[elsewhere] != nil)
        for _ in paths { brush.signal() }
        wait { catalog.icons.count == paths.count + 1 }
        precondition(!paths.contains(elsewhere) && catalog.icons[missing] == nil)
    }
}
