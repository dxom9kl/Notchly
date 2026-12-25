import Foundation
import Combine

enum FriendAction: String, CaseIterable, Codable {
    case treat, pet, play, walk, nap
    var title:String {
        switch self {
        case .treat: tr("Нагодувати","Feed","Покормить")
        case .pet: tr("Погладити","Pet","Погладить")
        case .play: tr("Пограти","Play","Поиграть")
        case .walk: tr("Прогулянка","Walk","Прогулка")
        case .nap: tr("Сон","Nap","Сон")
        }
    }
    var symbol:String {
        switch self {
        case .treat:"fork.knife"
        case .pet:"heart.fill"
        case .play:"tennisball.fill"
        case .walk:"figure.walk"
        case .nap:"moon.zzz.fill"
        }
    }
}

enum FriendItem: String, CaseIterable, Codable {
    case biscuit, ball, blanket, collar, gold, crown, toy, scarf, mint, ribbon
    case fish, apple, yarn, comet, pillow, hoodie, coat, cap
    enum Kind: String, Codable { case food, toy, bed, collar, hat, clothing }
    enum Rarity:CaseIterable {
        case common,rare,epic,legendary
        var title:String {
            switch self {
            case .common: tr("Звичайний","Common","Обычный")
            case .rare: tr("Рідкісний","Rare","Редкий")
            case .epic: tr("Епічний","Epic","Эпический")
            case .legendary: tr("Легендарний","Legendary","Легендарный")
            }
        }
    }
    var rarity:Rarity {
        switch level {
        case 1: .common
        case 2,3: .rare
        case 4: .epic
        default: .legendary
        }
    }
    var kind:Kind {
        switch self {
        case .biscuit,.mint,.fish,.apple: .food
        case .ball,.toy,.yarn,.comet: .toy
        case .blanket,.pillow: .bed
        case .collar,.gold,.scarf: .collar
        case .crown,.ribbon,.cap: .hat
        case .hoodie,.coat: .clothing
        }
    }
    var title:String {
        switch self {
        case .biscuit:tr("Печиво","Biscuit","Печенье")
        case .mint:tr("М’ята","Mint","Мята")
        case .ball:tr("М’яч","Ball","Мяч")
        case .toy:tr("Зірочка","Star","Звезда")
        case .blanket:tr("Плед","Blanket","Плед")
        case .scarf:tr("Шарф","Scarf","Шарф")
        case .collar:tr("Нашийник","Collar","Ошейник")
        case .gold:tr("Золотий нашийник","Gold collar","Золотой ошейник")
        case .crown:tr("Корона","Crown","Корона")
        case .fish:tr("Рибка","Fish","Рыбка")
        case .apple:tr("Яблуко","Apple","Яблоко")
        case .yarn:tr("Клубок","Yarn","Клубок")
        case .comet:tr("Комета","Comet","Комета")
        case .pillow:tr("Подушка","Pillow","Подушка")
        case .hoodie:tr("Худі","Hoodie","Худи")
        case .coat:tr("Дощовик","Raincoat","Дождевик")
        case .cap:tr("Кепка","Cap","Кепка")
        case .ribbon:tr("Бант","Ribbon","Бант")
        }
    }
    var cost:Int {
        switch self {
        case .biscuit,.ball:0
        case .blanket,.collar,.apple:12
        case .toy,.scarf,.fish,.yarn:26
        case .mint,.ribbon,.cap,.pillow:40
        case .gold,.hoodie:75
        case .crown,.comet,.coat:150
        }
    }
    var level:Int {
        switch self {
        case .biscuit,.ball,.collar,.blanket,.apple:1
        case .toy,.scarf,.mint,.fish,.yarn:2
        case .ribbon,.cap,.pillow:3
        case .gold,.hoodie:4
        case .crown,.comet,.coat:5
        }
    }
    var symbol:String {
        switch self {
        case .biscuit:"birthday.cake.fill"
        case .mint:"leaf.fill"
        case .ball:"tennisball.fill"
        case .toy:"star.fill"
        case .blanket:"bed.double.fill"
        case .scarf:"wind"
        case .collar,.gold:"circle.dotted"
        case .crown:"crown.fill"
        case .fish:"fish.fill"
        case .apple:"leaf.circle.fill"
        case .yarn:"circle.hexagongrid.fill"
        case .comet:"sparkles"
        case .pillow:"bed.double.circle.fill"
        case .hoodie:"tshirt.fill"
        case .coat:"cloud.rain.fill"
        case .cap:"graduationcap.fill"
        case .ribbon:"gift.fill"
        }
    }
}

struct FriendJournal: Codable, Equatable {
    var name = ""
    var minutes = 0
    var points = 0
    var care:[String:Date] = [:]
    var asleepUntil:Date?
    var toys:[String:String] = [:]
    /// Points, credits and other bookkeeping must never wake a sleeping pet.
    struct Appearance:Equatable {
        var toys:[String:String]
        var asleepUntil:Date?
    }
    var appearance:Appearance { .init(toys:toys,asleepUntil:asleepUntil) }
    var level:Int { 1 + min(49,max(0,points)/50) }
    func sleeping(at date:Date) -> Bool { asleepUntil.map { $0 > date } == true }
    func mood(_ action:FriendAction,at date:Date) -> Double {
        let hours = date.timeIntervalSince(care[action.rawValue] ?? date)/3600
        return max(0,min(1,1 - hours/(action == .walk ? 12:8)))
    }
    func available(_ action: FriendAction,at date:Date) -> Bool {
        !sleeping(at:date) && date.timeIntervalSince(care[action.rawValue] ?? .distantPast) >= 3
    }
    func equipped(_ kind:FriendItem.Kind) -> FriendItem? {
        toys[kind.rawValue].flatMap(FriendItem.init(rawValue:))
    }
    /// A hint appears only while interacting with the pet. Use a stable
    /// order for equally low needs, and never interrupt a nap.
    func request(at date:Date) -> FriendAction? {
        guard !sleeping(at:date) else { return nil }
        let actions:[FriendAction] = [.treat,.walk,.play,.pet]
        return actions.filter { mood($0,at:date) <= 0.23 }.min { mood($0,at:date) < mood($1,at:date) }
    }
    func wearing(_ item:FriendItem) -> Bool { toys[item.kind.rawValue] == item.rawValue }
}

struct FriendAlbum: Codable, Equatable {
    var owners:[String:FriendJournal] = [:]
    var coins = 20
    var unlocked:Set<FriendItem> = [.ball,.biscuit]
    var gifted:Date?

    func record(_ pet:DockPet) -> FriendJournal { owners[pet.rawValue] ?? FriendJournal() }
    mutating func name(_ pet:DockPet,_ value:String) {
        owners[pet.rawValue,default:FriendJournal()].name = String(value.filter { !$0.isNewline }.prefix(24))
    }
    mutating func credit(_ pet:DockPet,minutes n:Int,at date:Date) {
        guard pet.keepsJournal,n > 0 else { return }
        var j = record(pet)
        let previous = j.minutes
        j.minutes = min(99_999_999,max(0,previous)+min(n,1440))
        let earned = (j.minutes/10)-(previous/10)
        j.points = min(999_999,j.points+earned)
        coins = min(99_999,coins+earned)
        for a in FriendAction.allCases where j.care[a.rawValue] == nil {
            j.care[a.rawValue] = date.addingTimeInterval(-3600)
        }
        owners[pet.rawValue] = j
    }
    @discardableResult
    mutating func interact(_ pet:DockPet,_ action:FriendAction,at date:Date) -> Bool {
        var profile = record(pet)
        guard pet.keepsJournal,profile.available(action,at:date) else { return false }
        let previous = profile.care[action.rawValue] ?? .distantPast
        if action == .nap { profile.asleepUntil = date.addingTimeInterval(15*60) }
        if date.timeIntervalSince(previous) >= 120 {
            let before = profile.level
            profile.points = min(999_999,profile.points+5)
            coins = min(99_999,coins+2+(profile.level > before ? 10:0))
        }
        profile.care[action.rawValue] = date
        owners[pet.rawValue] = profile
        return true
    }
    mutating func wake(_ pet:DockPet) {
        owners[pet.rawValue]?.asleepUntil = nil
    }
    mutating func gift(at date:Date) -> Bool {
        guard gifted.map({ $0 < date && !Calendar.current.isDate($0,inSameDayAs:date) }) ?? true else { return false }
        coins = min(99_999,coins+8)
        gifted = date
        return true
    }
    mutating func buy(_ pet:DockPet,_ item:FriendItem) -> Bool {
        guard pet.keepsJournal,!unlocked.contains(item),coins >= item.cost,record(pet).level >= item.level else { return false }
        coins -= item.cost
        unlocked.insert(item)
        return true
    }
    mutating func wear(_ pet:DockPet,_ item:FriendItem) {
        guard pet.keepsJournal,unlocked.contains(item) else { return }
        var profile = record(pet)
        profile.toys[item.kind.rawValue] = profile.wearing(item) ? nil:item.rawValue
        owners[pet.rawValue] = profile
    }
    static func decode(_ data:Data) -> Self? {
        guard let album = try? JSONDecoder().decode(Self.self,from:data), (0...99_999).contains(album.coins),
              album.owners.values.allSatisfy({ (0...99_999_999).contains($0.minutes) && (0...999_999).contains($0.points) }) else { return nil }
        return album
    }
}

extension DockPet {
    var keepsJournal:Bool { self == .cat || self == .dog || self == .hamster }
}

@MainActor
final class DockCare:ObservableObject {
    @Published private(set) var album:FriendAlbum
    @Published private(set) var action:FriendAction?
    @Published private(set) var played:DockPet?
    @Published private(set) var recovered = false
    static let key = "dock.friends.v1"
    private let defaults:UserDefaults
    private var active:DockPet?
    private var last:TimeInterval?
    private var elapsed:[DockPet:TimeInterval] = [:]
    private var timer:Task<Void,Never>?
    private var actionReset:Task<Void,Never>?

    init(_ defaults:UserDefaults) {
        self.defaults = defaults
        let data = defaults.data(forKey:Self.key)
        if let data,let loaded = FriendAlbum.decode(data) { album = loaded }
        else {
            album = FriendAlbum()
            if let data {
                if defaults.data(forKey:Self.key+".backup") == nil { defaults.set(data,forKey:Self.key+".backup") }
                recovered = true
            }
        }
    }
    func change(_ update:(inout FriendAlbum) -> Void) {
        var next = album
        update(&next)
        guard next != album else { return }
        album = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data,forKey:Self.key) }
    }
    /// Called once by the controller, never per screen or per animation frame.
    func visible(_ target:DockPet?,at time:TimeInterval = ProcessInfo.processInfo.systemUptime,now:Date = .now) {
        let target = target?.keepsJournal == true ? target:nil
        if let last,let active {
            let total = (elapsed[active] ?? 0)+max(0,min(120,time-last))
            elapsed[active] = total.truncatingRemainder(dividingBy:60)
            let count = Int(total/60)
            if count > 0 { change { $0.credit(active,minutes:count,at:now) } }
        }
        self.last = target == nil ? nil:time
        if target == active { return }
        active = target
        timer?.cancel();timer = nil
        if let target {
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(60),tolerance:.seconds(3)) } catch { return }
                    guard let self,self.active == target else { return }
                    self.visible(target)
                }
            }
        }
    }
    func perform(_ action:FriendAction,for pet:DockPet) {
        guard self.action == nil else { return }
        var applied = false
        change { applied = $0.interact(pet,action,at:.now) }
        guard applied else { return }
        self.action = action;played = pet
        actionReset?.cancel()
        actionReset = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            self?.action = nil;self?.played = nil
        }
    }
    func reset(_ pet:DockPet?,at time:TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if pet == nil || active == pet { last = active == nil ? nil:time }
        if pet == nil || played == pet {
            actionReset?.cancel();actionReset = nil
            played = nil;action = nil
        }
        if let pet {
            elapsed[pet] = nil
            change { $0.owners[pet.rawValue] = nil }
        } else {
            elapsed = [:]; recovered = false
            change { $0 = FriendAlbum() }
            defaults.removeObject(forKey:Self.key)
        }
    }
}
