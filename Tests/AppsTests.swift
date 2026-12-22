import AppKit
import Combine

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
        let catalog = AppCatalog(), start = Date(), notes = "/System/Applications/Notes.app"
        func passed(until done: () -> Bool) -> String {
            while !done(), Date() < start + 120 { RunLoop.main.run(until: Date() + 0.01) }
            return String(format: "%.1f s", Date().timeIntervalSince(start))
        }
        var early: Int?, batch: [String: NSImage]?
        let watching = [catalog.$scanned.sink { if $0 { early = catalog.icons.count } }, catalog.$icons.dropFirst().sink { batch = batch ?? $0 }]
        catalog.refresh(first: [notes])
        let list = passed { catalog.scanned }
        let paths = catalog.entries.map(\.id)
        for path in ["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app", notes] { precondition(paths.contains(path)) }
        precondition(Set(paths).count == paths.count && catalog.entries.allSatisfy { !$0.name.isEmpty && !$0.name.hasSuffix(".app") })

        // The list doesn't wait for the icons, and the chosen apps get theirs first.
        let icons = passed { batch != nil }
        precondition(early == 0 && batch!.count == 7 && batch![notes]?.size == CGSize(width: 48, height: 48))
        withExtendedLifetime(watching) {}
        print("\(paths.count) apps after \(list), the first icons after \(icons)")
    }
}
