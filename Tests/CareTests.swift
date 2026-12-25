import Foundation
import CoreGraphics

@main
struct CareTests {
    @MainActor static func main() throws {
        let time = Date(timeIntervalSince1970:1_715_000_000)
        let domain = "care-test-" + UUID().uuidString
        let settings = UserDefaults(suiteName:domain)!
        defer { settings.removePersistentDomain(forName:domain) }
        var sleepy = FriendAlbum()
        let resting = sleepy.record(.hamster).appearance
        for elapsed in 1...120 {
            sleepy.credit(.hamster,minutes:1,at:time+Double(elapsed*60))
            precondition(sleepy.record(.hamster).appearance == resting)
        }
        precondition(sleepy.record(.hamster).minutes == 120)
        precondition(sleepy.interact(.hamster,.nap,at:time+7200))
        precondition(sleepy.record(.hamster).appearance != resting)
        sleepy.wake(.hamster)
        precondition(sleepy.record(.hamster).appearance == resting)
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
        var companion = FriendAlbum()
        companion.credit(.hamster,minutes:12,at:time)
        precondition(companion.record(.hamster).request(at:time) == nil)
        precondition(companion.record(.hamster).request(at:time+8*3600) == .treat)
        _ = companion.interact(.hamster,.nap,at:time+8*3600)
        precondition(companion.record(.hamster).request(at:time+8*3600+90) == nil)
        companion.coins = 1000
        precondition(!companion.buy(.cat,.coat))
        companion.owners[DockPet.cat.rawValue] = FriendJournal(points:220)
        for item in FriendItem.allCases {
            let old = companion.coins
            if !companion.unlocked.contains(item) {
                precondition(companion.buy(.cat,item) && companion.coins == old-item.cost)
            }
            precondition(!companion.buy(.cat,item))
            companion.wear(.cat,item)
            precondition(companion.record(.cat).equipped(item.kind) == item)
        }
        let saved = try JSONEncoder().encode(companion)
        precondition(FriendAlbum.decode(saved) == companion)
        restored.visible(.dog,at:0,now:time)
        restored.reset(.dog,at:59)
        restored.visible(nil,at:65,now:time+65)
        precondition(restored.album.record(.dog).minutes == 0)
        for origin in [CGFloat(-1920),0,1512] {
            let rail = CGRect(x:origin,y:128,width:660,height:60)
            let card = CGRect(x:origin+160,y:187,width:288,height:72)
            let second = CGRect(x:origin+500,y:188,width:160,height:90)
            let high = CGRect(x:origin,y:242,width:660,height:90)
            for c in stride(from:CGFloat(0),through:660,by:5) {
                let lane = FriendPath.lane(rail:rail,center:c,halfWidth:21,height:26,obstacles:[card,second,high])!
                for x in [lane.lowerBound,lane.upperBound] {
                    let body = CGRect(x:origin+x-21,y:188,width:42,height:26)
                    precondition(!body.intersects(card) && !body.intersects(second))
                }
            }
            precondition(FriendPath.lane(rail:rail,center:440,halfWidth:21,height:26,obstacles:[high]) == 26...634)
            precondition(FriendPath.lane(rail:rail,center:125,halfWidth:21,height:26,obstacles:[rail]) == nil)
        }
        for x in stride(from:CGFloat(-240),through:42,by:14) {
            for y in stride(from:CGFloat(-148),through:42,by:13) {
                var flight = FriendThrow(start:CGSize(width:x,height:y),predicted:CGSize(width:x*4,height:y*3))
                for i in 0..<160 {
                    flight.step(i%10 == 0 ? 0.12:1/60)
                    precondition(FriendThrow.clamp(flight.offset) == flight.offset && flight.offset.width.isFinite && flight.offset.height.isFinite)
                }
                precondition(flight.settled)
            }
        }
        print("PASS — 315 throws, three display origins, obstructed paths, rarity and time reset")
        print("PASS — time across displays, gifts, store, naps, wake, local recovery and reset")
    }
}
