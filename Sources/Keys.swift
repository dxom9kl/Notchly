import Combine
import CoreGraphics

/// A control that the keyboard can reach.
struct KeySpot: Equatable {
    let id: String
    let frame: CGRect
    /// Where the arrows arrive when they come from the menu.
    let first: Bool
    let round: CGFloat
    let act: () -> Void
    /// The left and right arrow change a value here, like the place in a song.
    let turn: ((Int) -> Void)?
    /// The space bar marks it, like a file.
    let mark: (() -> Void)?
    /// The delete key takes it away.
    let drop: (() -> Void)?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.frame == b.frame && a.first == b.first }
}

enum KeyWay { case left, right, up, down }

/// Things in rows of the same length. Most of them can be out of sight, where they have no frame.
struct KeyGrid: Equatable {
    var ids: [String] = []
    var columns = 1

    func step(from index: Int, _ way: KeyWay) -> Int? {
        switch way {
        case .left: index % columns == 0 ? nil : index - 1
        case .right: index % columns == columns - 1 || index + 1 >= ids.count ? nil : index + 1
        case .up: index < columns ? nil : index - columns
        // The last row can be shorter than the others.
        case .down: index / columns == (ids.count - 1) / columns ? nil : min(index + columns, ids.count - 1)
        }
    }
}

enum KeyMap {
    /// The nearest control in a direction. Left and right stay in the same row, up and down may go a little aside.
    static func nearest(from here: CGRect, _ way: KeyWay, among frames: [CGRect]) -> Int? {
        func gap(_ a: ClosedRange<CGFloat>, _ b: ClosedRange<CGFloat>) -> CGFloat { max(0, a.lowerBound - b.upperBound, b.lowerBound - a.upperBound) }
        let across = way == .left || way == .right
        func price(_ frame: CGRect) -> CGFloat? {
            let ahead = switch way {
            case .left: here.midX - frame.midX
            case .right: frame.midX - here.midX
            case .up: here.midY - frame.midY
            case .down: frame.midY - here.midY
            }
            let aside = across ? gap(frame.minY...frame.maxY, here.minY...here.maxY) : gap(frame.minX...frame.maxX, here.minX...here.maxX)
            // Something that only begins a little further is still beside or above.
            let clear = across ? gap(frame.minX...frame.maxX, here.minX...here.maxX) : gap(frame.minY...frame.maxY, here.minY...here.maxY)
            guard ahead > 2, across ? aside == 0 : clear > 0 || ahead > here.height / 2 else { return nil }
            let middle = across ? abs(frame.midY - here.midY) : abs(frame.midX - here.midX)
            return clear + 2 * aside + middle * (across ? 0.6 : 0.25)
        }
        return frames.indices.compactMap { index in price(frames[index]).map { (index, $0) } }.min { $0.1 < $1.1 }?.0
    }
}

/// Moves through the panel without a mouse. The arrows begin in the menu: left and right turn the pages,
/// up and down go into the page, and there they jump from one control to the nearest one.
@MainActor
final class KeyPilot: ObservableObject {
    enum Key { case way(KeyWay), enter, space, delete, page(Int) }

    /// The control that the keys are on. Nil while they are in the menu.
    @Published private(set) var spot: KeySpot?
    /// Whether somebody uses the keyboard. Only then the controls tell where they are.
    @Published private(set) var active = false
    /// Something that may still have to be scrolled into view.
    @Published private(set) var wanted: String?
    var turnPage: (Int) -> Void = { _ in }
    var playPause: () -> Void = {}
    /// Every page has its own controls and its own list. One that is leaving can come back without telling again where they are.
    private(set) var page = ""
    private var known: [String: [KeySpot]] = [:]
    private var grids: [String: KeyGrid] = [:]
    private var enters = false
    private var beats = 0

    private var spots: [KeySpot] { known[page] ?? [] }
    private var grid: KeyGrid { grids[page] ?? KeyGrid() }

    func wake() { if !active { active = true } }

    /// The mouse is back, or the panel has closed.
    func rest() {
        leave()
        if active { active = false }
    }

    /// Back to the menu.
    func leave() {
        enters = false
        if spot != nil { spot = nil }
        if wanted != nil { wanted = nil }
    }

    func turned(to page: String) {
        leave()
        self.page = page
    }

    /// A page has a list whose order is known.
    func see(_ grid: KeyGrid, on page: String) { grids[page] = grid }

    /// The controls of a page have moved, or there are other ones.
    func see(_ list: [KeySpot], on page: String) {
        known[page] = list
        guard page == self.page else { return }
        if enters, !list.isEmpty { return enter() }
        guard let id = wanted ?? spot?.id else { return }
        let now = list.first { $0.id == id }
        // A thing out of sight comes with the next scroll.
        if let now { if now != spot { spot = now } } else if !grid.ids.contains(id) { leave() }
    }

    private func enter() {
        enters = spots.isEmpty
        guard let entry = spots.first(where: \.first) ?? spots.first(where: { $0.id == grid.ids.first })
                ?? spots.min(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) else { return }
        go(entry.id)
    }

    private func go(_ id: String) {
        wanted = id
        if let there = spots.first(where: { $0.id == id }) { spot = there }
    }

    /// Whether the key had a meaning. `text` is what stands in a text field that is being edited.
    /// A key that is held down walks through a page, but it presses nothing and stays on the page.
    func press(_ key: Key, text: String? = nil, held: Bool = false) -> Bool {
        if text?.isEmpty == false {
            // While somebody writes, only the way down to the results belongs to the panel, and a space is a space.
            switch key {
            case .way(.down): break
            case .space: return false
            default: if spot == nil { return false }
            }
        }
        wake()
        if held {
            if case .way(let way) = key { move(way, held: true) }
            return true
        }
        switch key {
        case .page(let step): turnPage(step)
        case .space:
            if let mark = spot?.mark { mark() } else { playPause() }
        case .delete:
            guard let drop = spot?.drop else { return false }
            drop()
        case .enter:
            if let spot { spot.act() } else if text == nil { enter() } else { return false }
        case .way(let way): move(way)
        }
        return true
    }

    private func move(_ way: KeyWay, held: Bool = false) {
        guard let spot else {
            if held { return }
            switch way {
            case .left: turnPage(-1)
            case .right: turnPage(1)
            case .up, .down: enter()
            }
            return
        }
        if let turn = spot.turn, way == .left || way == .right {
            // A player doesn't need thirty jumps in a second.
            beats = held ? beats + 1 : 0
            return beats % 4 == 0 ? turn(way == .right ? 1 : -1) : ()
        }
        // A key that is held down can be faster than the list scrolls.
        if let index = grid.ids.firstIndex(of: wanted ?? spot.id), let next = grid.step(from: index, way) { return go(grid.ids[next]) }
        let others = spots.filter { $0.id != spot.id && !(grid.ids.contains(spot.id) && grid.ids.contains($0.id)) }
        if let index = KeyMap.nearest(from: spot.frame, way, among: others.map(\.frame)) { return go(others[index].id) }
        // The menu hangs below the page, and above it the way begins anew.
        if !held, way == .down || way == .up { leave() }
    }
}
