import CoreGraphics

extension GhoulMask {
    func utility(_ key: String) -> Bool {
        func wrench() {
            start(18,23)
            curve(6,45,21,60,34,67)
            curve(36,69,36,76,36,84)
            to(64,84)
            to(64,72)
            curve(64,60,98,56,82,23)
            to(79,47)
            to(50,64)
            to(21,47)
            finish(steel)
        }
        switch key {
        case "feedback assistant":
            box(silver,16,19,68,54,13)
            face(silver,(33,68),(33,84),(51,69))
            line(cut,8,(50,31),(50,46))
            oval(red,50,59,5)
        case "airport utility":
            start(18,39)
            curve(36,21,64,21,82,39)
            finish(silver,10)
            start(30,52)
            curve(43,40,57,40,70,52)
            finish(silver,10)
            start(39,65)
            curve(45,59,55,59,61,65)
            to(50,77)
            finish(red)
        case "apps":
            box(steel,18,18,64,16,8)
            oval(cut,29,25,5)
            oval(silver,29,25,2)
            line(cut,3,(32,28),(36,32))
            for x: CGFloat in [18,42,66] {
                box(x == 42 ? red:silver,x,42,16,16,4)
                box(silver,x,65,16,16,4)
            }
        case "audio midi setup":
            for x: CGFloat in [20,35,50,65,80] { box(silver,x-6,47,12,35,3) }
            for x: CGFloat in [27,42,72] { box(cut,x-5,47,10,21,2) }
            for (x,y) in [(25,24),(50,34),(75,27)] as [Point] {
                line(steel,3,(x,18),(x,39))
                box(x == 50 ? red:silver,x-8,y-4,16,8,3)
            }
        case "automator":
            line(steel,6,(50,16),(50,25))
            box(silver,20,20,60,37,17)
            box(cut,28,29,44,19,9)
            line(red,7,(39,38),(61,38))
            box(steel,39,58,22,6,2)
            box(silver,16,65,68,19,9)
        case "bluetooth file exchange":
            line(silver,7,(27,31),(70,68),(48,85),(48,15),(70,32),(27,69))
            line(red,7,(38,40),(59,58))
        case "chess":
            start(31,68)
            curve(32,54,52,54,48,40)
            curve(42,45,36,45,30,51)
            to(21,43)
            to(39,27)
            to(37,13)
            to(48,20)
            curve(76,19,82,42,71,68)
            finish(silver)
            oval(cut,43,32,3)
            start(55,26)
            curve(66,31,70,44,64,57)
            finish(cut,4)
            box(red,26,70,50,5,2)
            box(silver,21,78,60,8,4)
        case "colorsync utility":
            wrench()
            face(silver,(50,13),(74,27),(50,41),(26,27))
            face(steel,(26,27),(50,41),(50,58),(26,44))
            face(red,(50,41),(74,27),(74,44),(50,58))
        case "console":
            box(silver,13,20,74,60,9)
            box(cut,18,25,64,50,5)
            line(red,5,(26,36),(38,45),(26,54))
            line(silver,5,(50,39),(72,39))
            line(steel,5,(50,52),(63,52))
            line(steel,4,(26,65),(56,65))
        case "contacts":
            box(silver,15,17,56,66,8)
            oval(cut,43,40,11)
            start(24,68)
            curve(24,49,62,49,62,68)
            finish(cut)
            for y: CGFloat in [18,41,64] { box(y == 41 ? red:steel,75,y,10,18,3) }
        case "dictionary":
            face(red,(57,15),(78,15),(78,37),(68,31),(57,37))
            line(silver,7,(18,75),(36,28),(54,75))
            line(silver,5,(25,59),(47,59))
            line(silver,4,(14,77),(24,77))
            line(silver,4,(48,77),(58,77))
            oval(silver,70,67,10)
            oval(cut,70,67,4.5)
            start(64,51)
            curve(77,47,79,52,79,60)
            finish(silver,5)
            line(silver,5,(79,59),(79,75),(84,75))
        case "digital color meter":
            for i in 0..<12 { rotated(CGFloat(i)*30) { oval(steel,50,19,5.5) } }
            line(silver,10,(33,67),(55,45))
            line(cut,3,(40,60),(50,50))
            line(red,13,(55,45),(72,28))
            line(red,6,(46,36),(64,54))
        case "disk utility":
            wrench()
            face(silver,(50,13),(74,26),(74,44),(50,58),(26,44),(26,26))
            oval(cut,50,35,13)
            oval(red,50,35,7)
        case "font book":
            face(steel,(70,16),(83,23),(83,77),(70,84))
            box(red,70,40,13,20,1)
            start(27,38)
            curve(33,27,56,28,56,45)
            curve(56,58,50,73,34,73)
            curve(16,73,17,49,54,50)
            finish(silver,8)
            line(silver,8,(56,45),(56,68),(61,72))
        case "freeform":
            box(steel,16,26,68,48,20)
            for ink in [cut,silver] {
                start(16,54)
                curve(26,57,29,38,38,39)
                curve(47,40,32,64,44,61)
                curve(54,59,56,34,63,40)
                curve(68,44,55,66,85,48)
                finish(ink,ink == cut ? 12:6)
            }
            oval(red,81,27,6)
        case "games":
            face(steel,(24,48),(12,53),(22,35),(48,30),(38,43))
            face(steel,(52,76),(47,88),(65,78),(70,52),(57,62))
            start(25,51)
            curve(39,27,58,14,86,14)
            curve(86,42,73,61,49,75)
            finish(silver)
            oval(cut,63,37,9)
            start(28,62)
            curve(17,65,15,77,14,86)
            curve(23,85,35,83,38,72)
            finish(red)
        case "grapher":
            for (shift,ink) in [(0,red),(6,silver),(22,steel)] as [(CGFloat,CGColor)] {
                start(15,47+shift)
                curve(43,15+shift,57,79+shift,85,22+shift)
                to(85,55)
                curve(57,112,43,48,15,80)
                finish(ink)
            }
        case "home":
            line(silver,8,(17,46),(50,17),(83,46))
            box(silver,69,20,9,16,2)
            face(steel,(23,48),(50,24),(77,48),(77,82),(23,82))
            face(cut,(31,52),(50,35),(69,52),(69,74),(31,74))
            face(red,(39,55),(50,45),(61,55),(61,67),(39,67))
        case "image capture":
            box(silver,14,19,72,61,7)
            box(cut,19,24,62,49,3)
            oval(steel,32,37,7)
            face(silver,(19,66),(39,47),(45,53),(59,34),(81,55),(81,73),(19,73))
            oval(cut,65,65,23)
            oval(red,65,65,19)
            line(silver,4,(65,54),(65,74))
            line(silver,4,(56,66),(65,75),(74,66))
        case "image playground":
            oval(silver,54,45,33)
            oval(cut,54,45,28)
            oval(red,48,34,7)
            start(28,55)
            curve(41,41,44,66,57,51)
            curve(66,40,70,38,81,48)
            curve(75,77,40,82,28,55)
            finish(steel)
            oval(cut,27,72,16)
            oval(silver,27,72,12)
            oval(cut,27,72,7)
        case "journal":
            for side in 0..<2 {
                start(16,15)
                curve(33,19,48,23,48,40)
                curve(48,50,48,57,48,69)
                curve(43,51,34,50,16,44)
                finish(side == 0 ? silver:steel)
                start(25,51)
                curve(58,59,53,76,25,85)
                finish(side == 0 ? steel:red)
                c.translateBy(x:100,y:0)
                c.scaleBy(x:-1,y:1)
            }
        case "magnifier":
            line(silver,9,(60,60),(82,82))
            oval(silver,42,42,28)
            oval(cut,42,42,22)
            line(red,4,(30,42),(54,42))
            line(red,4,(42,30),(42,54))
        case "migration assistant":
            oval(silver,50,50,36)
            oval(cut,50,50,30)
            line(steel,7,(29,50),(65,50))
            line(red,8,(51,34),(67,50),(51,66))
        case "mission control":
            box(silver,13,19,40,28,5)
            box(steel,13,53,40,28,5)
            box(silver,59,27,28,46,5)
            line(cut,4,(18,61),(48,61))
            oval(red,21,61,4)
        case "news":
            box(silver,19,19,62,62,11)
            face(cut,(19,31),(69,81),(54,81),(19,46))
            face(cut,(31,19),(46,19),(81,54),(81,69))
            start(19,46)
            to(54,81)
            to(30,81)
            curve(24,81,19,76,19,70)
            finish(red)
        case "passwords":
            for x: CGFloat in [28,72,50] {
                let ink = x == 50 ? red:(x == 28 ? silver:steel)
                oval(cut,x,34,17)
                oval(ink,x,34,14)
                oval(cut,x,31,5)
                line(ink,8,(x,45),(x,79))
                face(ink,(x,54),(x+10,60),(x+5,65),(x+10,70),(x,78))
            }
        default: return false
        }
        return true
    }
}
