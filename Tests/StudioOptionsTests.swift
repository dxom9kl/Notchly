import Foundation
import AppKit

@main
struct StudioOptionsTests {
    static func main() throws {
        var options = StudioOptions()
        precondition(StudioCommand.allCases.count == 13 && Set(StudioCommand.allCases.map(\.binding)).count == 13)
        precondition(options.commands.count == 6 && options.bindings.count == 3)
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
        precondition(fresh.commands.count == 6 && fresh.actions == [.open,.save] && fresh.tools == [.select,.arrow,.pen])
        precondition(fresh.letter(.stamp) == "p" && fresh.letter(.arrow) == "e" && fresh.letter(.pen) == "a")
        precondition(fresh.importing(Data("invalid".utf8)) == nil)
        options.version = 9
        let unknown = try JSONEncoder().encode(options)
        precondition(fresh.importing(unknown) == nil)
        print("StudioOptionsTests passed: 13 action slots, command order, edit keys, safe backup and recovery")
    }
}
