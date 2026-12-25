import Foundation

struct IconStamp: Codable, Equatable, Sendable {
    enum Mark:String,Codable,CaseIterable {
        case native,letter,symbol,outline,picture
        var name:String {
            switch self {
            case .native: tr("Як у Finder","Finder","Как в Finder")
            case .letter: tr("Літера","Letter","Буква")
            case .symbol: tr("Символ","Symbol","Символ")
            case .outline: tr("Логотип","Logo","Логотип")
            case .picture: tr("Малюнок","Image","Картинка")
            }
        }
    }
    enum Tile:String,Codable,CaseIterable {
        case rounded,round,square,clear
        var glyph:String {
            switch self {
            case .rounded:"app.fill"
            case .round:"circle.fill"
            case .square:"square.fill"
            case .clear:"circle.dashed"
            }
        }
    }
    static let symbols = ["star.fill","heart.fill","bolt.fill","sparkles","moon.stars.fill","sun.max.fill","command","gamecontroller.fill",
        "paperplane.fill","message.fill","bubble.left.and.text.bubble.right.fill","bell.fill","safari.fill","cloud.fill","leaf.fill","flame.fill",
        "camera.fill","music.note","play.fill","headphones","terminal.fill","swift","hammer.fill","archivebox.fill",
        "calendar","clock.fill","envelope.fill","book.fill","doc.fill","gearshape.fill","lock.fill","person.fill"]
    var mark:Mark = .outline
    var tile:Tile = .rounded
    var text = ""
    var symbol = "star.fill"
    var paper:UInt32 = 0x5657c7
    var ink:UInt32 = 0xffffff
    var shine = true
    var border = false
    var picture:Data?
    var valid:Bool {
        // Emoji of several parts are held together by a joiner, which counts as a control character.
        guard text.count <= 2,text.utf8.count <= 64,
              text.unicodeScalars.allSatisfy({ $0 == "\u{200D}" || !CharacterSet.controlCharacters.contains($0) }),
              Self.symbols.contains(symbol),max(paper,ink) <= 0xffffff else { return false }
        if let picture { return picture.count <= IconPhoto.maxBytes }
        return mark != .picture
    }
}

struct IconPack:Codable,Equatable,Identifiable,Sendable {
    static let current = 1
    static let maxFile = 12 * 1024 * 1024
    static let suffix = "notchlyicons"
    var version = Self.current
    var id = UUID()
    var name:String
    var base:DockIcons
    var stamps = [String:IconStamp]()

    static func identifier(path:String,bundle:String?) -> String {
        if let value = bundle, validKey(value) { return value }
        let file = URL(fileURLWithPath:path).deletingPathExtension().lastPathComponent
        return "app." + file.utf8.prefix(110).map { String(format:"%02x",$0) }.joined()
    }
    private static func validKey(_ key:String) -> Bool {
        !key.isEmpty && key.utf8.count <= 240 && !key.contains("..") &&
        key.utf8.allSatisfy { c in (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || [45,46,95].contains(c) }
    }
    static func title(_ raw:String) -> String {
        String(raw.components(separatedBy:.controlCharacters).joined().trimmingCharacters(in:.whitespacesAndNewlines).prefix(48))
    }
    var valid:Bool {
        version == Self.current && !name.isEmpty && name == Self.title(name) && name.utf8.count < 300 &&
            stamps.count <= 256 && stamps.allSatisfy { Self.validKey($0.key) && $0.value.valid } && bytes <= 8*1024*1024
    }
    var bytes:Int { stamps.values.reduce(0) { $0 + ($1.picture?.count ?? 0) } }
    func sharing() throws -> Data {
        guard valid else { throw IconError.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maxFile else { throw IconError.full }
        return data
    }
    static func imported(_ data:Data) throws -> Self {
        guard data.count <= maxFile,var set = try? JSONDecoder().decode(Self.self,from:data),set.valid else { throw IconError.invalid }
        for (key,stamp) in set.stamps where stamp.picture != nil {
            guard let bytes = stamp.picture,let raster = IconPhoto.raster(bytes) else { throw IconError.invalid }
            set.stamps[key]?.picture = try IconPhoto.png(raster)
        }
        guard set.valid else { throw IconError.full }
        // An import must never be able to replace an existing set by ID.
        set.id = UUID()
        return set
    }
}

struct IconShelf:Codable,Equatable,Sendable {
    var packs:[IconPack] = []
    var valid:Bool {
        packs.count <= 40 && Set(packs.map(\.id)).count == packs.count &&
        packs.allSatisfy(\.valid) && packs.reduce(0) { $0+$1.bytes } <= 24*1024*1024
    }
    func pack(_ id:UUID?) -> IconPack? { packs.first { $0.id == id } }
    func unique(_ name:String) -> String {
        let title = IconPack.title(name)
        let first = title.isEmpty ? tr("Мої значки","My icons","Мои значки"):title
        var candidate = first,index = 1
        while packs.contains(where:{ $0.name.localizedCaseInsensitiveCompare(candidate) == .orderedSame }) {
            index += 1;candidate = String(first.prefix(43))+" \(index)"
        }
        return candidate
    }

    mutating func choose(_ pack:IconPack?,profile:inout DockProfile,base:DockIcons) {
        profile.icons = pack?.base ?? base
        profile.iconPack = pack?.id
        profile.synchronizeIcons = false
        if profile.theme == .ghoul { profile.ghoulIcons = false }
    }
    mutating func install(_ pack:IconPack,profile:inout DockProfile) throws {
        var next = self
        var copy = pack
        copy.name = unique(pack.name)
        next.packs.append(copy)
        guard next.valid else { throw IconError.full }
        self = next
        choose(copy,profile:&profile,base:copy.base)
    }
    mutating func duplicate(_ profile:inout DockProfile,empty:Bool = false) throws {
        var set = !empty && !(profile.theme == .ghoul && profile.matchesTheme) ? pack(profile.iconPack):nil
        if set == nil {
            let style = empty ? DockIcons.original:profile.style(for:profile.theme)
            set = .init(name:empty ? "":style.title+tr(" · копія"," · copy"," · копия"),base:style)
        }
        guard var copy = set else { return }
        copy.id = UUID()
        try install(copy,profile:&profile)
    }
    mutating func change(_ stamp:IconStamp?,for key:String,in profile:inout DockProfile) throws {
        var draft = self,next = profile
        if next.theme == .ghoul && next.matchesTheme {
            guard stamp != nil else { return }
            // The first manual edit starts a copy, leaving the pre-theme pack alone.
            next.iconPack = nil
        }
        if draft.pack(next.iconPack) == nil {
            guard stamp != nil else { return }
            try draft.duplicate(&next)
        }
        guard let i = draft.packs.firstIndex(where:{ $0.id == next.iconPack }) else { throw IconError.invalid }
        draft.packs[i].stamps[key] = stamp
        guard draft.valid else { throw IconError.full }
        self = draft
        profile = next
    }
    mutating func remove(_ id:UUID,options:inout DockOptions) {
        packs.removeAll { $0.id == id }
        for i in options.profiles.indices where options.profiles[i].iconPack == id {
            options.profiles[i].iconPack = nil
        }
    }
    func save(_ file:URL) throws {
        guard valid else { throw IconError.invalid }
        let data = try PropertyListEncoder().encode(self)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:file,options:.atomic)
    }
    static func load(_ file:URL) throws -> Self {
        guard FileManager.default.fileExists(atPath:file.path) else { return .init() }
        let data = try IconPhoto.read(file,limit:40*1024*1024)
        guard let shelf = try? PropertyListDecoder().decode(Self.self,from:data),shelf.valid else { throw IconError.invalid }
        return shelf
    }
}
