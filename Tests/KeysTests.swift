import CoreGraphics
import Foundation

/// Walks through made-up pages with the arrow keys.
@main
struct KeysTests {
    @MainActor static func main() {
        // Seven columns, the last row has only three things.
        let grid = KeyGrid(ids: (0..<17).map(String.init), columns: 7)
        precondition(grid.step(from: 0, .left) == nil && grid.step(from: 0, .right) == 1 && grid.step(from: 0, .up) == nil && grid.step(from: 0, .down) == 7)
        precondition(grid.step(from: 6, .right) == nil && grid.step(from: 7, .left) == nil && grid.step(from: 9, .up) == 2)
        precondition(grid.step(from: 13, .down) == 16 && grid.step(from: 14, .down) == nil && grid.step(from: 16, .right) == nil)
        precondition(KeyGrid(ids: ["a", "b"], columns: 2).step(from: 1, .down) == nil)

        // A player: a cover, a letter beside the name, a line for the time, three buttons and one at the right.
        let cover = CGRect(x: 0, y: 3, width: 108, height: 108), letter = CGRect(x: 230, y: 10, width: 17, height: 17), time = CGRect(x: 126, y: 45, width: 330, height: 16)
        let back = CGRect(x: 205, y: 78, width: 39, height: 30), play = CGRect(x: 258, y: 78, width: 39, height: 30), next = CGRect(x: 311, y: 78, width: 39, height: 30), sound = CGRect(x: 420, y: 79, width: 36, height: 28)
        let player = [cover, letter, time, back, play, next, sound]
        func go(_ from: CGRect, _ way: KeyWay) -> CGRect? { let others = player.filter { $0 != from }; return KeyMap.nearest(from: from, way, among: others).map { others[$0] } }
        precondition(go(play, .left) == back && go(play, .right) == next && go(next, .right) == sound && go(sound, .right) == nil)
        precondition(go(play, .up) == time && go(time, .up) == letter && go(letter, .up) == nil && go(letter, .down) == time)
        precondition(go(time, .down) == play && go(sound, .down) == nil && go(back, .left) == cover && go(cover, .right) != nil)

        // The way through a page: the menu, the page, the menu again.
        let keys = KeyPilot()
        var pages = 0, pauses = 0, clicks: [String] = [], seconds = 0
        keys.turned(to: "page")
        keys.turnPage = { pages += $0 }
        keys.playPause = { pauses += 1 }
        func spot(_ id: String, _ frame: CGRect, first: Bool = false, turn: ((Int) -> Void)? = nil, mark: (() -> Void)? = nil, drop: (() -> Void)? = nil) -> KeySpot {
            KeySpot(id: id, frame: frame, first: first, round: 8, act: { clicks.append(id) }, turn: turn, mark: mark, drop: drop)
        }
        precondition(!keys.active && keys.press(.way(.right)) && keys.active && pages == 1 && keys.press(.way(.left)) && pages == 0)
        // The controls tell where they are only after the first key.
        precondition(keys.press(.way(.down)) && keys.spot == nil)
        keys.see([spot("back", back), spot("play", play, first: true), spot("next", next), spot("time", time, turn: { seconds += $0 * 5 })], on: "page")
        precondition(keys.spot?.id == "play" && keys.press(.enter) && clicks == ["play"])
        precondition(keys.press(.way(.right)) && keys.spot?.id == "next" && keys.press(.way(.right)) && keys.spot?.id == "next" && pages == 0)
        precondition(keys.press(.way(.up)) && keys.spot?.id == "time" && keys.press(.way(.left)) && keys.press(.way(.right)) && keys.press(.way(.right)) && seconds == 5)
        precondition(keys.press(.way(.down)) && keys.press(.way(.down)) && keys.spot == nil && keys.press(.space) && pauses == 1 && keys.press(.page(-1)) && pages == -1)

        // A control that moves keeps the ring, one that is gone gives it back.
        precondition(keys.press(.enter) && keys.spot?.id == "play")
        keys.see([spot("play", play.offsetBy(dx: 0, dy: 40))], on: "page")
        precondition(keys.spot?.frame.minY == play.minY + 40)
        keys.see([spot("other", back)], on: "page")
        precondition(keys.spot == nil)

        // A page that comes back as it was doesn't tell again where its controls are. Others may say what they like.
        keys.see([spot("play", play, first: true), spot("time", time, turn: { seconds += $0 * 5 })], on: "page")
        keys.turned(to: "other")
        precondition(keys.press(.way(.down)) && keys.spot == nil)
        keys.turned(to: "page")
        keys.see([spot("elsewhere", back, first: true)], on: "other")
        precondition(keys.spot == nil && keys.press(.way(.down)) && keys.spot?.id == "play")

        // A key that is held down walks and turns the time slowly. It clicks nothing and never leaves the page.
        let before = (clicks.count, pages, pauses, seconds)
        precondition(keys.press(.enter, held: true) && keys.press(.space, held: true) && keys.press(.page(1), held: true) && keys.press(.way(.down), held: true) && keys.spot?.id == "play")
        precondition(keys.press(.way(.up), held: true) && keys.spot?.id == "time" && keys.press(.way(.up), held: true) && keys.spot?.id == "time")
        for _ in 0..<8 { precondition(keys.press(.way(.right), held: true)) }
        precondition(before.0 == clicks.count && before.1 == pages && before.2 == pauses && seconds == before.3 + 10)
        // Above the first control the way begins anew.
        precondition(keys.press(.way(.up)) && keys.spot == nil && keys.press(.way(.left), held: true) && pages == before.1)

        // A long list. Things out of sight are asked for and come later.
        keys.turned(to: "files")
        keys.see(KeyGrid(ids: (0..<9).map { "file\($0)" }, columns: 2), on: "files")
        var marked = 0, dropped = 0
        func files(_ range: Range<Int>, _ up: CGFloat = 0) -> [KeySpot] {
            range.map { spot("file\($0)", CGRect(x: CGFloat($0 % 2) * 230, y: 36 + CGFloat($0 / 2) * 41 - up, width: 220, height: 37), mark: { marked += 1 }, drop: { dropped += 1 }) }
        }
        let all = spot("all", CGRect(x: 0, y: 0, width: 120, height: 30))
        precondition(keys.press(.way(.up)))
        keys.see([all] + files(0..<4), on: "files")
        precondition(keys.spot?.id == "file0" && keys.press(.way(.down)) && keys.press(.way(.down)))
        precondition(keys.wanted == "file4" && keys.spot?.id == "file2")
        keys.see([all] + files(2..<6, 41), on: "files")
        precondition(keys.spot?.id == "file4" && keys.press(.space) && keys.press(.delete) && marked == 1 && dropped == 1 && pauses == 1)
        precondition(keys.press(.way(.up)) && keys.press(.way(.up)) && keys.press(.way(.up)) && keys.wanted == "all")

        // A search field: with text in it the keys belong to the writer, except the way down to the results.
        keys.turned(to: "apps")
        precondition(keys.press(.way(.right), text: "") && pages == 0 && !keys.press(.enter, text: "") && !keys.press(.delete, text: ""))
        precondition(!keys.press(.way(.right), text: "no") && !keys.press(.space, text: "no") && !keys.press(.enter, text: "no") && !keys.press(.delete, text: "no"))
        keys.see([spot("app", back)], on: "apps")
        precondition(keys.press(.way(.down), text: "no") && keys.spot?.id == "app" && !keys.press(.space, text: "no") && keys.press(.enter, text: "no") && clicks.last == "app")
        keys.rest()
        precondition(!keys.active && keys.spot == nil)
        print("PASS — grids, the nearest control, the menu, long lists and text fields")
    }
}
