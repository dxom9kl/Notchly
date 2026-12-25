import AppKit

// Some apps draw their own icon for the Dock. ChatGPT lets people choose one, others show the date in it. They bring a small plug-in
// for that, and macOS runs it next to its Dock. This program does the same for the Dock of Notchly: it loads one plug-in,
// gives it a tile, writes the picture to its output and ends.
//
// It's a program of its own, with a signature of its own, because foreign code must not get the permissions that people gave Notchly.
// `DockTile` in the app starts it in such a way that macOS doesn't lend it any of them.

/// Keeps what the plug-in puts into it. Nothing of that reaches the Dock of macOS.
final class Tile: NSDockTile {
    private var view: NSView?
    private(set) var isDrawn = false
    override var size: NSSize { NSSize(width: 128, height: 128) }
    override var contentView: NSView? { get { view } set { view = newValue } }
    override var badgeLabel: String? { get { nil } set {} }
    override func display() { isDrawn = true }
}

/// The plug-in may read what it needs, but it can't write, use the network, or start and control other programs.
func closeDoors() -> Bool {
    typealias Close = @convention(c) (UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    let anywhere = UnsafeMutableRawPointer(bitPattern: -2)
    guard let close = dlsym(anywhere, "sandbox_init") else { return false }
    let rules = "(version 1)(allow default)" + ["network*", "file-write*", "process-exec*", "process-fork", "appleevent-send", "device-camera", "device-microphone"]
        .map { "(deny \($0))" }.joined()
    return unsafeBitCast(close, to: Close.self)(rules, 0, nil) == 0
}

func picture(of view: NSView, side: Int) -> Data? {
    let frame = NSRect(x: 0, y: 0, width: 128, height: 128)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.contentView = view
    view.frame = frame
    view.layoutSubtreeIfNeeded()
    guard let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .displayP3) else { return nil }
    sheet.size = frame.size
    view.cacheDisplay(in: frame, to: sheet)
    return sheet.representation(using: .png, properties: [:])
}

// 0 with a picture, 1 when the app keeps its usual icon, 2 when this program was started in a wrong way.
let words = CommandLine.arguments
guard words.count == 3, let side = Int(words[2]), (16...1024).contains(side), closeDoors() else { exit(2) }
_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)
let app = URL(fileURLWithPath: words[1])
guard let name = Bundle(url: app)?.object(forInfoDictionaryKey: "NSDockTilePlugIn") as? String, !name.contains("/"),
      let plugin = Bundle(url: app.appendingPathComponent("Contents/PlugIns/" + name)), (try? plugin.loadAndReturnError()) != nil,
      let kind = plugin.principalClass as? NSObject.Type, let artist = kind.init() as? NSDockTilePlugIn else { exit(1) }
let tile = Tile()
artist.setDockTile(tile)
// Some plug-ins have to load their picture first.
let end = Date(timeIntervalSinceNow: 1)
while !tile.isDrawn, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
guard let view = tile.contentView, let data = picture(of: view, side: side) else { exit(1) }
FileHandle.standardOutput.write(data)
exit(0)
