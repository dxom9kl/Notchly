import Foundation
import AppKit

@main
struct StudioOptionsTests {
    static func main() throws {
        func route(_ path:String) -> StudioRoute? {
            URL(string:"notchly-studio://"+path).flatMap { StudioRoute($0,enabled:true,scheme:"notchly-studio") }
        }
        precondition(route("quick") == .command(.quick))
        precondition(route("record-screen") == .command(.recordScreen))
        precondition(route("translate?to=zh-Hans") == .translate("zh-Hans"))
        precondition(route("open?path=%2Ftmp%2Ftwo%20words.png") == .file("/tmp/two words.png"))
        for path in ["open?path=relative","open?path=//server","open?path=/tmp/x&path=/tmp/y",
                     "record?start=1","pin/abc","clear","foo@example.com","edit?id=missing","quick#x"] {
            precondition(route(path) == nil)
        }
        precondition(StudioRoute(URL(string:"notchly-studio://quick")!,enabled:false) == nil)
        var options = StudioOptions()
        for (i,name) in StudioSkin.names.enumerated() {
            options.options["skin"] = name
            precondition(options.skin == StudioSkin.presets[i])
        }
        for channel in 0...255 {
            let shade = UInt32(channel)*0x010101
            let light = StudioSkin.luminance(shade)+0.05
            let ratio = StudioSkin.darkInk(on:shade) ? light/0.05:1.05/light
            precondition(ratio >= 4.5)
        }
        var custom = StudioOptions()
        custom.options = ["skin":"custom","skin.panel":"ffffff","skin.canvas":"e6ecfe","skin.accent":"fcdb49"]
        let palette = custom.skin
        precondition(StudioSkin.darkInk(on:palette.panel) && StudioSkin.darkInk(on:palette.accent))
        precondition(!StudioSkin.darkInk(on:StudioSkin.standard.panel))
        precondition(StudioCommand.allCases.count == 13 && Set(StudioCommand.allCases.map(\.binding)).count == 13)
        precondition(options.commands.count == 6 && options.bindings.count == 2)
        precondition(!options.combo(.quick).isSet,"⌥⌘S stays with the editors that save everything with it")
        options.assign(KeyCombo(1,2048),to:.history)
        options.assign(KeyCombo(1,2048),to:.gif)
        precondition(!options.combo(.history).isSet && options.combo(.gif).isSet)
        options.rebind(.pen,to:"a")
        precondition(options.letter(.pen) == "a" && options.letter(.arrow) == "p")
        options.rebind(.stamp,to:"p")
        precondition(Set(options.tools.map(options.letter)).count == StudioTool.allCases.count)
        options.online = true;options.editable = true;options.urls = true
        options.commands = [.quick,.scroll,.quick,.history]
        options.actions = [.open,.open]
        options.tools = [.arrow,.arrow,.pen]
        options.options = ["movie.private":"/tmp/synthetic/project","film.fps":"60","scroll.speed":"3"]
        options.stillName = "My picture"
        let portable = try options.backup()
        let fresh = StudioOptions().importing(portable)!
        precondition(!fresh.online && !fresh.editable && !fresh.urls)
        precondition(!String(decoding:portable,as:UTF8.self).contains("/tmp/"))
        precondition(fresh.options["film.fps"] == "60" && fresh.commands.prefix(2) == [.quick,.scroll])
        precondition(fresh.commands.count == 6 && fresh.actions == [.open,.save,.upload] && fresh.tools == [.select,.arrow,.pen])
        // Older backups acquire the new action once. An explicit decision to
        // hide that action must survive export and the next relaunch.
        options.options["upload.hidden"] = "1"
        let hidden = try options.backup()
        let restored = fresh.importing(hidden)!
        precondition(restored.actions == [.open,.save])
        let again = try restored.backup()
        precondition(fresh.importing(again)?.actions == restored.actions)
        precondition(!restored.online && !restored.editable && !restored.urls)
        precondition(fresh.letter(.stamp) == "p" && fresh.letter(.arrow) == "e" && fresh.letter(.pen) == "a")
        precondition(fresh.importing(Data("invalid".utf8)) == nil)
        options.version = 9
        let unknown = try JSONEncoder().encode(options)
        precondition(fresh.importing(unknown) == nil)
        print("StudioOptionsTests passed: 13 action slots, command order, edit keys, safe backup and recovery")
    }
}
