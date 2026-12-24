import AppKit

@main
struct ShotsTests {
    @MainActor
    static func main() async throws {
        // What is chosen: inside of the screen, in whole pixels, also when the mouse goes backwards.
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        precondition(Area.between(CGPoint(x: 300, y: 400), CGPoint(x: 100, y: 200), in: screen) == CGRect(x: 100, y: 200, width: 200, height: 200))
        precondition(Area.between(CGPoint(x: 1400, y: 900), CGPoint(x: 1600, y: 1200), in: screen) == CGRect(x: 1400, y: 900, width: 70, height: 56))
        precondition(Area.between(CGPoint(x: 100, y: 100), CGPoint(x: 40, y: 130), square: true, in: screen) == CGRect(x: 40, y: 100, width: 60, height: 60))
        precondition(Area.snapped(CGRect(x: 10.3, y: 10.8, width: 20.1, height: 0), scale: 2) == CGRect(x: 10.5, y: 11, width: 20, height: 0.5))
        precondition(Area.moved(CGRect(x: 10, y: 10, width: 100, height: 50), by: CGSize(width: -40, height: 2000), in: screen) == CGRect(x: 0, y: 906, width: 100, height: 50))
        let area = CGRect(x: 100, y: 100, width: 200, height: 100)
        precondition(Grip.at(CGPoint(x: 304, y: 197), on: area) == .bottomRight && Grip.at(CGPoint(x: 200, y: 95), on: area) == .top && Grip.at(CGPoint(x: 200, y: 150), on: area) == nil)
        precondition(Grip.bottomRight.pull(area, to: CGPoint(x: 50, y: 60), in: screen) == CGRect(x: 50, y: 60, width: 50, height: 40))
        precondition(Grip.left.pull(area, to: CGPoint(x: -30, y: 700), in: screen) == CGRect(x: 0, y: 100, width: 300, height: 100))
        // The tools stay on the screen: below, above, and inside of an area that is as big as the screen.
        let tools = CGSize(width: 700, height: 84)
        precondition(Area.tools(tools, for: area, in: screen, top: 38) == CGPoint(x: 8, y: 212))
        precondition(Area.tools(tools, for: CGRect(x: 600, y: 400, width: 300, height: 540), in: screen, top: 38).y == 304)
        precondition(CGRect(origin: Area.tools(tools, for: screen, in: screen, top: 38), size: tools).maxY < 950)

        // Drawing, changing and the way back.
        var drawing = Drawing()
        let box = Mark(kind: .box, points: [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60)])
        drawing.add(Mark(kind: .arrow, points: [.zero, .zero]))
        precondition(drawing.marks.isEmpty && !drawing.canUndo, "A click without a drag draws nothing")
        drawing.add(box)
        for _ in 1 ... 2 { drawing.add(Mark(kind: .number, points: [CGPoint(x: 200, y: 200)], number: drawing.nextNumber)) }
        precondition(drawing.marks.map(\.number) == [0, 1, 2] && drawing.nextNumber == 3)
        drawing.remove(drawing.marks[1].id)
        precondition(drawing.nextNumber == 3)
        drawing.undo()
        precondition(drawing.marks.count == 3 && drawing.canRedo)
        drawing.redo()
        precondition(drawing.marks.count == 2 && !drawing.canRedo)
        drawing.replace(box.moved(by: CGSize(width: 5, height: -5)))
        precondition(drawing.marks[0].box == CGRect(x: 15, y: 5, width: 100, height: 50))
        drawing.replace(drawing.marks[0])
        drawing.undo()
        precondition(drawing.marks[0] == box, "Nothing changed, so there was nothing to take back")
        var words = Mark(kind: .text, points: [CGPoint(x: 5, y: 5)], text: "Hi")
        drawing.add(words)
        words.text = " "
        drawing.replace(words)
        precondition(!drawing.marks.contains { $0.kind == .text }, "An emptied text disappears")
        // A click takes the edge of an empty box, not what is inside of it.
        precondition(box.contains(CGPoint(x: 12, y: 30)) && !box.contains(CGPoint(x: 60, y: 35)) && !box.contains(CGPoint(x: 140, y: 30)))
        let line = Mark(kind: .line, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)], size: .small)
        precondition(line.contains(CGPoint(x: 52, y: 47)) && !line.contains(CGPoint(x: 70, y: 40)))
        precondition(Drawing().mark(at: .zero) == nil && drawing.mark(at: CGPoint(x: 200, y: 200))?.number == 2)

        // The finished picture has every pixel of the display, and marks where they were drawn.
        func picture(_ width: Int, _ height: Int, _ color: (Int, Int) -> CGFloat) -> CGImage {
            let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            for y in 0 ..< height { for x in 0 ..< width { c.setFillColor(CGColor(srgbRed: color(x, y), green: color(x, y), blue: color(x, y), alpha: 1)); c.fill(CGRect(x: x, y: height - 1 - y, width: 1, height: 1)) } }
            return c.makeImage()!
        }
        func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
            var dot: [UInt8] = [0, 0, 0, 0]
            let c = CGContext(data: &dot, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return dot.prefix(3).map(Int.init)
        }
        // The left upper quarter is black, the rest is white. Every other column of the lower half is dark: that is "text".
        let desk = MarkPainter.Source(image: picture(200, 120) { x, y in x < 100 && y < 60 ? 0 : y >= 60 && x % 2 == 0 ? 0.1 : 1 }, frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        precondition(desk.scale == 2)
        let part = MarkPainter.render(CGRect(x: 40, y: 20, width: 40, height: 20), marks: [], source: desk)!
        precondition(part.width == 80 && part.height == 40 && pixel(part, 2, 2) == [0, 0, 0] && pixel(part, 60, 2) == [255, 255, 255])
        let red = Mark(kind: .box, points: [CGPoint(x: 60, y: 5), CGPoint(x: 90, y: 25)], ink: .red, size: .small)
        let drawn = MarkPainter.render(desk.frame, marks: [red], source: desk)!
        precondition(drawn.width == 200 && drawn.height == 120)
        precondition(pixel(drawn, 120, 30)[0] > 240 && pixel(drawn, 120, 30)[1] < 90 && pixel(drawn, 150, 30) == [255, 255, 255], "\(pixel(drawn, 120, 30)) \(pixel(drawn, 150, 30))")
        // A mark outside of the area changes nothing.
        precondition(pixel(MarkPainter.render(CGRect(x: 0, y: 0, width: 20, height: 20), marks: [red], source: desk)!, 10, 10) == [0, 0, 0])
        // Hidden details are gone from the file: neighbors have the same color, and the same mark looks the same again.
        let blur = Mark(kind: .blur, points: [CGPoint(x: 10, y: 32), CGPoint(x: 74, y: 56)], size: .small), hidden = MarkPainter.render(desk.frame, marks: [blur], source: desk)!
        precondition(pixel(hidden, 40, 80) == pixel(hidden, 41, 80) && pixel(hidden, 180, 80) != pixel(hidden, 181, 80))
        let shades = Set((0 ..< 8).map { pixel(hidden, 24 + $0 * 16, 80)[0] })
        precondition(shades.count > 3 && shades.allSatisfy { (100 ... 180).contains($0) }, "The squares differ a little by chance: \(shades)")
        precondition(MarkPainter.mosaic(blur, desk)!.dataProvider!.data! as Data == MarkPainter.mosaic(blur, desk)!.dataProvider!.data! as Data)
        // Over the edge of the picture there is nothing to hide, and nothing breaks.
        _ = MarkPainter.render(desk.frame, marks: [Mark(kind: .blur, points: [CGPoint(x: -30, y: -30), CGPoint(x: 300, y: 20)])], source: desk)!
        for kind in Mark.Kind.allCases {
            for size in Mark.Size.allCases {
                let mark = Mark(kind: kind, points: [CGPoint(x: 30, y: 30), CGPoint(x: 50, y: 20), CGPoint(x: 60, y: 40)], ink: .green, size: size, text: "Аа", number: 12)
                precondition(MarkPainter.render(desk.frame, marks: [mark], source: desk) != nil && mark.reach.contains(mark.frame))
            }
        }
        // The arrow is broad at its head and ends exactly where the mouse was.
        let arrow = MarkPainter.arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), line: 5)
        precondition(arrow.contains(CGPoint(x: 97, y: 0)) && arrow.contains(CGPoint(x: 80, y: 7)) && !arrow.contains(CGPoint(x: 20, y: 7)) && arrow.boundingBox.maxX < 103)

        // Shortcuts belong to places on the keyboard and not to letters.
        precondition(PanelOptions.Shots.usual.area.label == "⇧⌘S" && PanelOptions.Shots.usual.screen.label == "⌥⇧⌘S" && PanelOptions.Shots.usual.words.label == "⌃⇧⌘S")
        precondition(KeyCombo(code: 1, flags: [.command, .shift, .capsLock]) == PanelOptions.Shots.usual.area && KeyCombo.letter(1) == "S")
        precondition(KeyCombo(code: 1, flags: []) == nil && KeyCombo(code: 1, flags: .shift) == nil && KeyCombo(code: 96, flags: [])?.label == "F5" && KeyCombo(code: 200, flags: .command) == nil)
        precondition(!KeyCombo.none.isSet && KeyCombo.none.label.isEmpty && !KeyCombo.none.belongsToSystem && KeyCombo.none.menuKey == nil)
        precondition(PanelOptions.Shots.usual.area.menuKey?.0 == "s" && PanelOptions.Shots.usual.area.menuKey?.1 == [.command, .shift])

        // Which windows a click can mean: not the Dock, the menu bar, tiny ones or Notchly itself.
        func window(_ id: Int, layer: Int = 0, pid: Int32 = 1, alpha: Double = 1, _ frame: CGRect = CGRect(x: 0, y: 40, width: 300, height: 200)) -> [String: Any] {
            [kCGWindowNumber as String: CGWindowID(id), kCGWindowLayer as String: layer, kCGWindowOwnerPID as String: pid_t(pid), kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowOwnerName as String: "App \(id)"]
        }
        let list = ScreenShooter.windowList([window(1, layer: 101), window(2, layer: 25), window(3), window(4, layer: 20), window(5, pid: 77), window(6, alpha: 0), window(7, CGRect(x: 0, y: 0, width: 20, height: 20)), window(8, layer: 3)], own: 77)
        precondition(list.map(\.id) == [1, 3, 8] && list[1].app == "App 3")
        precondition(list.map(\.canIsolate) == [false,true,false])
        var spotlight = window(11,layer:25)
        spotlight[kCGWindowOwnerName as String] = "Spotlight"
        let search = ScreenShooter.windowList([spotlight,window(12,layer:25)],own:77)
        precondition(search.count == 1 && search.first?.transient == true && search.first?.canIsolate == false)
        for overlay in [list[0],search[0],list[2]] {
            precondition(!overlay.matches(overlay.pid,size:overlay.frame.size))
        }
        var normal = list[1]
        precondition(normal.matches(normal.pid,size:normal.frame.size))
        precondition(!normal.matches(normal.pid+1,size:normal.frame.size))
        precondition(!normal.matches(normal.pid,size:.init(width:199,height:301)))
        normal.clipped = true
        precondition(!normal.matches(normal.pid,size:normal.frame.size))

        // Files: a name of their own, nothing is written over, and the density of the display.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchlyShots-\(UUID().uuidString)/New")
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let png = await Shots.png(drawn, scale: 2)!
        let first = Shots.write(png, in: folder, name: "Shot")!, second = Shots.write(png, in: folder, name: "Shot")!
        precondition(first.lastPathComponent == "Shot.png" && second.lastPathComponent == "Shot 2.png")
        precondition(Shots.read(first.path)?.size == CGSize(width: 200, height: 120) && Shots.read(folder.path + "/missing.png") == nil)
        precondition(NSBitmapImageRep(data: png)!.size == NSSize(width: 100, height: 60))
        precondition(Shots.write(png, in: URL(fileURLWithPath: "/System/Notchly"), name: "Shot") == nil)
        let small = Shots.small(drawn, side: 100)
        precondition(small.size == NSSize(width: 50, height: 30))

        // The list keeps only paths and forgets files that are gone. A new picture goes to the clipboard and to the front.
        let domain = "NotchlyTests." + UUID().uuidString, defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set([second.path, "/gone.png", first.path, second.path], forKey: "panel.shots.recent")
        let shots = Shots(defaults: defaults)
        var copied = 0, news: [ShotNews] = [], text = ""
        shots.source = ShotSource(allowed: { true }, ask: { true }, freeze: { _ in [] }, window: { _ in nil }, words: { _ in "One\nTwo" })
        shots.options.folder = folder.path
        shots.copyPicture = { _ in copied += 1 }
        shots.copyWords = { text = $0 }
        shots.announce = { news.append($0) }
        func wait(_ done: () -> Bool) async { for _ in 0 ..< 200 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }
        shots.look()
        await wait { shots.items.count == 2 }
        precondition(shots.items.map(\.url.lastPathComponent) == ["Shot 2.png", "Shot.png"])
        precondition(shots.unavailable == 1)
        shots.take(Capture(image: drawn, scale: 2))
        await wait { shots.items.count == 3 }
        precondition(copied == 1 && news.count == 1 && news[0].kind == .picture && shots.items[0].size.width == 200 && defaults.stringArray(forKey: "panel.shots.recent")?.first == shots.items[0].url.path)
        shots.options.saves = false
        shots.take(Capture(image: drawn, scale: 2))
        await wait { copied == 2 }
        precondition(copied == 2 && shots.items.count == 3)
        shots.read(drawn)
        await wait { !text.isEmpty }
        precondition(text == "One\nTwo" && news.last?.kind == .words && news.last?.detail == "One Two")
        let initial = text
        shots.picked("invalid")
        precondition(text == initial)
        shots.colorFormat = .rgb
        shots.picked("#FF0080")
        precondition(text == "rgb(255, 0, 128)" && news.last?.swatch == "#FF0080")
        precondition(Shots(defaults:defaults).colorFormat == .rgb)
        precondition(SampleColorFormat.hsl.format("#00FF00") == "hsl(120, 100%, 50%)")
        precondition(SampleColorFormat.hsl.format("#ffffff") == "hsl(0, 0%, 100%)")
        precondition(SampleColorFormat.hex.format("#a9b8c7") == "#A9B8C7")
        shots.options = PanelOptions.Shots()
        shots.options.folder = "/System/Notchly"
        shots.take(Capture(image: drawn, scale: 2))
        await wait { news.last?.kind == .failed }
        precondition(news.last?.kind == .failed && shots.items.count == 3, "A folder that can't be written says so")
        print("PASS — areas, grips, drawing and undo, hidden details, arrows, shortcuts, windows, files and the list of screenshots")
    }
}
