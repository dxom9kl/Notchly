import Foundation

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
        let catalog = AppCatalog()
        catalog.refresh()
        let end = Date() + 60
        while !catalog.scanned, Date() < end { RunLoop.main.run(until: Date() + 0.02) }
        let paths = catalog.entries.map(\.id)
        for path in ["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app", "/System/Applications/Notes.app"] { precondition(paths.contains(path)) }
        precondition(Set(paths).count == paths.count && catalog.entries.allSatisfy { !$0.name.isEmpty && !$0.name.hasSuffix(".app") })
        precondition(catalog.icon("/System/Applications/Notes.app").isValid)
    }
}
