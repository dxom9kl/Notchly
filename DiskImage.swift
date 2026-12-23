import AppKit
import SwiftUI

// Prepares the window that opens with the disk image: draws its background and tells the Finder where the icons are.
// Usage: diskimage <folder that becomes the disk image>
@main
struct DiskImage {
    static let window = CGSize(width: 640, height: 400)
    static let hamster = CGPoint(x: 160, y: 182), applications = CGPoint(x: 480, y: 182)
    static let picture = "window.tiff"

    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let hidden = folder.appendingPathComponent(".background", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try background().write(to: hidden.appendingPathComponent(picture))

        var store = FinderStore()
        try store.add(".", "bwsp", plist: [
            "WindowBounds": "{{240, 160}, {\(Int(window.width)), \(Int(window.height) + 28)}}",
            "ShowSidebar": false, "ContainerShowSidebar": false, "ShowToolbar": false, "ShowTabView": false,
            "ShowStatusBar": false, "ShowPathbar": false, "PreviewPaneVisibility": false, "SidebarWidth": 0
        ])
        try store.add(".", "icvp", plist: [
            "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0, "labelOnBottom": true,
            "showIconPreview": true, "showItemInfo": false, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
            "backgroundType": 2, "backgroundImageAlias": alias(volume: "Notchly", folder: ".background", file: picture),
            "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0
        ])
        store.add(".", "icvl", type: "type", Data("icnv".utf8))
        store.add(".", "vSrn", type: "long", Data([0, 0, 0, 1]))
        store.add("Notchly.app", place: hamster)
        store.add("Applications", place: applications)
        // People who see hidden files don't find them between the two icons.
        for (index, name) in [".background", ".DS_Store", ".VolumeIcon.icns", ".fseventsd", ".Trashes"].enumerated() {
            store.add(name, place: CGPoint(x: 120 + index * 100, y: 900))
        }
        try store.data().write(to: folder.appendingPathComponent(".DS_Store"))
    }

    /// One picture for normal and one for Retina displays. A little higher than the window, whose title bar differs between versions of macOS.
    @MainActor private static func background() throws -> Data {
        let size = CGSize(width: window.width, height: window.height + 40)
        let scene = ZStack(alignment: .top) {
            Night(moon: CGPoint(x: 0.5, y: hamster.y / size.width), radius: 0.062, horizon: 0.53)
            NotchOutline().fill(.black).frame(width: 150, height: 25)
            // The window can't know the language of the person, so it says it twice.
            VStack(spacing: 5) {
                Text("Перетягни хом’яка в «Програми»").font(.system(size: 16, weight: .bold, design: .rounded))
                Text("Drag the hamster into Applications").font(.system(size: 13, weight: .medium)).opacity(0.8)
            }.foregroundStyle(.white).position(x: size.width / 2, y: 342)
        }.frame(width: size.width, height: size.height)
        let pictures = try [1.0, 2.0].map { scale in
            let renderer = ImageRenderer(content: scene)
            renderer.scale = scale
            guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
            let bitmap = NSBitmapImageRep(cgImage: image)
            bitmap.size = size
            return bitmap
        }
        guard let data = NSBitmapImageRep.tiffRepresentationOfImageReps(in: pictures, using: .lzw, factor: 1) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    /// The Finder looks for the background with an alias, the old kind that knows a file by the names of its folder and its volume.
    private static func alias(volume: String, folder: String, file: String) -> Data {
        func name(_ text: String, _ length: Int) -> Data {
            var data = Data([UInt8(text.utf8.count)] + text.utf8)
            data.append(Data(count: length - data.count))
            return data
        }
        var body = Data()
        body.add(UInt16(0))                             // a file
        body.append(name(volume, 28))
        body.add(UInt32(0))                             // when the volume was made: unknown
        body.append(contentsOf: Array("H+".utf8))
        body.add(UInt16(5))                             // a volume that can be ejected
        body.add(UInt32(0))
        body.append(name(file, 64))
        body.append(Data(count: 16))                    // number, date, type and creator of the file
        body.add(UInt16.max)
        body.add(UInt16.max)
        body.append(Data(count: 16))
        let unicode: (String) -> Data = { text in
            var data = Data()
            data.add(UInt16(text.utf16.count))
            text.utf16.forEach { data.add($0) }
            return data
        }
        let parts: [(UInt16, Data)] = [(0, Data(folder.utf8)), (2, Data("\(volume):\(folder):\(file)".utf8)), (14, unicode(file)), (15, unicode(volume)),
                                       (18, Data("/\(folder)/\(file)".utf8)), (19, Data("/Volumes/\(volume)".utf8))]
        for (tag, value) in parts {
            body.add(tag)
            body.add(UInt16(value.count))
            body.append(value)
            if value.count % 2 == 1 { body.append(0) }
        }
        body.add(UInt16.max)
        body.add(UInt16(0))
        var data = Data(count: 4)
        data.add(UInt16(body.count + 8))
        data.add(UInt16(2))
        return data + body
    }
}

/// The smallest `.DS_Store`: one page with all records. The format is described at
/// https://metacpan.org/dist/Mac-Finder-DSStore/view/DSStoreFormat.pod
struct FinderStore {
    private var records: [(name: String, code: String, data: Data)] = []

    mutating func add(_ name: String, _ code: String, type: String, _ value: Data) {
        var data = Data()
        data.add(UInt32(name.utf16.count))
        name.utf16.forEach { data.add($0) }
        data.append(contentsOf: Array((code + type).utf8))
        if type == "blob" { data.add(UInt32(value.count)) }
        records.append((name, code, data + value))
    }

    mutating func add(_ name: String, _ code: String, plist: [String: Any]) throws {
        add(name, code, type: "blob", try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0))
    }

    mutating func add(_ name: String, place: CGPoint) {
        var data = Data()
        for value in [UInt32(place.x), UInt32(place.y), UInt32.max, 0xFFFF_0000] { data.add(value) }
        add(name, "Iloc", type: "blob", data)
    }

    func data() throws -> Data {
        let sorted = records.sorted { ($0.name.lowercased(), $0.code) < ($1.name.lowercased(), $1.code) }
        var page = Data()
        page.add(UInt32(0))
        page.add(UInt32(sorted.count))
        sorted.forEach { page.append($0.data) }
        guard page.count <= 0x1000 else { throw CocoaError(.fileWriteOutOfSpace) }

        // The file is a small heap. Three blocks are in use: this list of blocks, the root of the tree and its only page.
        let list = UInt32(0x2000), root = UInt32(0x20), leaf = UInt32(0x1000)
        var file = Data()
        file.add(UInt32(1))
        file.append(contentsOf: Array("Bud1".utf8))
        for value in [list, 0x800, list] { file.add(value) }
        file.append(Data(count: 16))
        for value in [2, 0, UInt32(sorted.count), 1, 0x1000] { file.add(value) }
        file.fill(to: 4 + Int(leaf))
        file.append(page)
        file.fill(to: 4 + Int(list))
        // An address holds the size of its block as a power of two in the lowest bits.
        for value in [3, 0, list | 11, root | 5, leaf | 12] { file.add(value) }
        file.fill(to: 4 + Int(list) + 8 + 256 * 4)
        file.add(UInt32(1))
        file.append(contentsOf: [4] + Array("DSDB".utf8))
        file.add(UInt32(1))
        // What is free, for every size of a block.
        for power in 0..<32 {
            let free: [UInt32] = switch power {
            case 6...10, 14...30: [1 << UInt32(power)]
            case 11: [0x800, 0x2800]
            case 12: [0x3000]
            default: []
            }
            file.add(UInt32(free.count))
            free.forEach { file.add($0) }
        }
        file.fill(to: 4 + Int(list) + 0x800)
        return file
    }
}

private extension Data {
    mutating func add(_ value: UInt16) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
    mutating func add(_ value: UInt32) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
    mutating func fill(to length: Int) { append(Data(count: length - count)) }
}
