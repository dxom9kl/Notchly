import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
enum IconPackTests {
    static func rejected(_ run:() throws -> Void) {
        do { try run();preconditionFailure("Should reject") } catch {}
    }
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("Notchly-IconTests-"+UUID().uuidString)
        try files.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? files.removeItem(at:root) }
        let file = root.appendingPathComponent("art.svg")
        func save(_ xml:String) throws { try Data(xml.utf8).write(to:file,options:.atomic) }
        try save(##"<svg width="54" height="72" viewBox="0 0 54 72" xmlns="http://www.w3.org/2000/svg"><circle fill="#fe2a3a" cx="27" cy="36" r="24"/></svg>"##)
        let bytes = try IconPhoto.load(file)
        guard let art = IconPhoto.raster(bytes) else { fatalError("Invalid normalized PNG") }
        precondition(art.width == 256 && art.height == 256)
        let ctx = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:1024,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(art,in:.init(x:0,y:0,width:256,height:256))
        let p = ctx.data!.assumingMemoryBound(to:UInt8.self),center = (128*256+128)*4
        precondition(p[3] == 0 && p[center+3] > 245 && p[center] > p[center+2])
        for xml in ["<!DOCTYPE svg><svg/>","<svg><image href='https://example.org'/></svg>",
                    "<svg><path fill='url(example)'/></svg>","<svg><script/></svg>",
                    "<svg width='1e32' height='30'/>","<svg><path style='fill:red'/></svg>",
                    "<svg onload='test()'/>","<svg><use href='file:///missing'/></svg>","broken"] {
            try save(xml)
            rejected { _ = try IconPhoto.load(file) }
        }
        try files.removeItem(at:file)
        let png = root.appendingPathComponent("art.png")
        try bytes.write(to:png)
        let copy = try IconPhoto.load(png)
        precondition(IconPhoto.raster(copy) != nil)
        try Data(count:IconPhoto.maxSource+1).write(to:png)
        rejected { _ = try IconPhoto.load(png) }
        try files.removeItem(at:png)
        let icns = root.appendingPathComponent("art.icns")
        let target = CGImageDestinationCreateWithURL(icns as CFURL,UTType.icns.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(target,art,nil)
        precondition(CGImageDestinationFinalize(target))
        let icnsCopy = try IconPhoto.load(icns)
        precondition(IconPhoto.raster(icnsCopy) != nil)
        try files.removeItem(at:icns)
        var options = DockOptions()
        var shelf = IconShelf()
        options.active.icons = .sorbet
        let key = IconPack.identifier(path:"/Users/synthetic/Applications/Demo.app",bundle:"org.example.demo")
        precondition(key == "org.example.demo")
        let item = IconStamp(mark:.picture,tile:.clear,picture:bytes)
        try shelf.change(item,for:key,in:&options.active)
        let first = shelf.pack(options.active.iconPack)!
        precondition(first.stamps[key] == item && first.base == .sorbet && shelf.packs.count == 1)
        var testShelf = shelf, zxc = options.active
        zxc.theme = .ghoul
        precondition(zxc.matchesTheme && zxc.style(for:.ghoul) == .ghoul && zxc.iconPack == first.id)
        try testShelf.change(nil,for:key,in:&zxc)
        precondition(testShelf == shelf && zxc.matchesTheme)
        try testShelf.change(IconStamp(mark:.letter,text:"K"),for:key,in:&zxc)
        precondition(!zxc.matchesTheme && zxc.iconPack != first.id)
        precondition(testShelf.pack(zxc.iconPack)?.base == .ghoul && testShelf.pack(first.id) == first)
        let serial = try first.sharing()
        precondition(!String(decoding:serial,as:UTF8.self).contains("/Users/"))
        options.duplicate()
        try shelf.duplicate(&options.active)
        let second = options.active.iconPack!
        precondition(second != first.id && shelf.pack(second)?.name != first.name)
        try shelf.change(IconStamp(mark:.letter,text:"Z"),for:key,in:&options.active)
        precondition(shelf.pack(first.id)?.stamps[key] == item && shelf.pack(second)?.stamps[key]?.text == "Z")
        try shelf.change(nil,for:key,in:&options.active)
        precondition(shelf.pack(second)!.stamps.isEmpty)
        let third = try IconPack.imported(serial)
        precondition(third.id != first.id && third.stamps[key]?.mark == .picture)
        try shelf.install(third,profile:&options.active)
        let prefs = try JSONEncoder().encode(options)
        precondition(DockOptions.decode(prefs)?.active.iconPack == third.id)
        let disk = root.appendingPathComponent("icons.plist")
        try shelf.save(disk)
        let restored = try IconShelf.load(disk)
        precondition(restored == shelf)
        let image = restored.pack(first.id)!.stamps[key]!.picture!
        precondition(IconPhoto.raster(image) != nil)
        shelf.remove(first.id,options:&options)
        precondition(options.profiles.first!.iconPack == nil && options.profiles.last!.iconPack == third.id)
        let previous = shelf
        var corrupt = first
        corrupt.stamps[key]?.picture = Data("junk".utf8)
        rejected { _ = try IconPack.imported(JSONEncoder().encode(corrupt)) }
        corrupt.stamps = ["../unknown":item]
        rejected { _ = try IconPack.imported(JSONEncoder().encode(corrupt)) }
        corrupt.version = .max
        rejected { _ = try IconPack.imported(JSONEncoder().encode(corrupt)) }
        rejected { _ = try IconPack.imported(Data("junk".utf8)) }
        precondition(shelf == previous)
        print("IconPackTests passed. SVG, ICNS, PNG, inactive references, imports, profile copies, reload, rename, reset and source removal")
    }
}
