import Foundation

@main
struct CareTests {
    @MainActor static func main() throws {
        let time = Date(timeIntervalSince1970:1_715_000_000)
        let domain = "care-test-" + UUID().uuidString
        let settings = UserDefaults(suiteName:domain)!
        defer { settings.removePersistentDomain(forName:domain) }
        var album = FriendAlbum()
        precondition(album.gift(at:time))
        precondition(!album.gift(at:time) && album.gift(at:time+86400))
        precondition(album.buy(.cat,.blanket))
        let coins = album.coins
        precondition(!album.buy(.dog,.blanket) && !album.buy(.cat,.crown) && coins == album.coins)
        album.wear(.dog,.blanket)
        precondition(album.record(.dog).wearing(.blanket))
        precondition(album.interact(.cat,.nap,at:time))
        precondition(!album.interact(.cat,.play,at:time+300))
        precondition(album.interact(.cat,.play,at:time+950))
        precondition(!album.interact(.cat,.play,at:time+951))
        precondition(!album.interact(.drone,.treat,at:time))
        let pets = DockCare(settings)
        pets.change { target in target = album }
        pets.visible(.cat,at:0,now:time)
        pets.visible(.cat,at:40,now:time+40)
        pets.visible(.cat,at:40,now:time+40)
        pets.visible(.cat,at:60,now:time+60)
        precondition(pets.album.record(.cat).minutes == 1)
        pets.visible(.dog,at:90,now:time+90)
        pets.visible(nil,at:150,now:time+150)
        pets.visible(.cat,at:11150,now:time+11150)
        pets.visible(nil,at:11180,now:time+11180)
        let restored = DockCare(settings)
        precondition(restored.album.record(.cat).minutes == 2 && restored.album.record(.dog).minutes == 1)
        restored.reset(.cat)
        precondition(restored.album.record(.cat).minutes == 0 && restored.album.unlocked.contains(.blanket))
        precondition(restored.album.record(.dog).minutes == 1)
        let bad = Data([0xff,0x00,0x14])
        settings.set(bad,forKey:DockCare.key)
        let safe = DockCare(settings)
        precondition(safe.recovered && settings.data(forKey:DockCare.key+".backup") == bad)
        precondition(safe.album == FriendAlbum())
        print("PASS — time across displays, gifts, store, naps, wake, local recovery and reset")
    }
}
