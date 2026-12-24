import Foundation

@main
enum BrowserPinTests {
    static func main() throws {
        let files = FileManager.default
        let support = files.temporaryDirectory.appendingPathComponent("Notchly-Browsers-"+UUID().uuidString)
        defer { try? files.removeItem(at:support) }
        for browser in DockBrowser.allCases {
            let root = support.appendingPathComponent(browser.directory)
            for group in ["Default","Profile 1","Profile 13","Profile 3","System Profile","Guest Profile","Profile A"] {
                try files.createDirectory(at:root.appendingPathComponent(group),withIntermediateDirectories:true)
            }
            try Data().write(to:root.appendingPathComponent("Profile 41"))
            try files.createSymbolicLink(at:root.appendingPathComponent("Profile 99"),withDestinationURL:root)
            let choices = browser.profiles(in:support)
            precondition(choices.map(\.id) == ["Default","Profile 1","Profile 3","Profile 13"])
            let app = DockEntry.app("/Applications/Browser.app")
            let normal = browser.arguments(app,fresh:false,incognito:false,support:support)
            precondition(normal == [])
            var space = DockProfile(.empty)
            space.add(app)
            precondition(space.browser(app.id,profile:choices[2],copy:true))
            let pinned = space.items[1]
            precondition(pinned.id != app.id && pinned.browserBadge == "3")
            precondition(!space.browser(app.id,profile:choices[2],copy:false))
            precondition(!space.browser(app.id,profile:choices[2],copy:true))
            space.sanitize()
            precondition(space.items == [app,pinned])
            let args = browser.arguments(pinned,fresh:false,incognito:true,support:support)!
            precondition(args == ["--profile-directory=Profile 3","--ignore-profile-directory-if-not-exists",
                                  browser == .edge ? "--inprivate":"--incognito","--new-window"])
            let data = try JSONEncoder().encode(space)
            let decoded = try JSONDecoder().decode(DockProfile.self,from:data)
            precondition(decoded == space)
            let folder = root.appendingPathComponent("Profile 3")
            try files.moveItem(at:folder,to:root.appendingPathComponent("Removed"))
            precondition(browser.arguments(pinned,fresh:false,incognito:false,support:support) == nil)
            try files.createDirectory(at:folder,withIntermediateDirectories:false)
            precondition(browser.arguments(pinned,fresh:true,incognito:false,support:support) == nil)
            precondition(space.browser(pinned.id,profile:browser.profiles(in:support)[2],copy:false))
            precondition(browser.arguments(space.items[1],fresh:false,incognito:false,support:support) != nil)
            let hostile = ["Profile 3/../Default","../Other","Profile 0\n"," --flag","Profile ","Profile 9 ","--new-window"]
            for name in hostile {
                var bad = app
                bad.options["profile"] = name
                precondition(browser.arguments(bad,fresh:true,incognito:false,support:support) == nil)
            }
        }
        print("BrowserPinTests passed. Folder names only, no browser content, no actual launch, no pin loss, refusal after removal and replacement")
    }
}
