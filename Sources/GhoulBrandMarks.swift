import CoreGraphics

extension GhoulMask {
    func brands(_ key: String) -> Bool {
        switch key {
        case "chatgpt","chatgpt atlas","openai","codex","codex beta","codex dev":
            for i in 0..<6 {
                rotated(CGFloat(i)*60) {
                    start(59,21)
                    curve(49,7,27.5,14,27.5,31)
                    to(27.5,50)
                    to(50,63)
                    finish(i == 2 ? red:silver,5.6)
                }
            }
        case "deepseek","deepseek harness":
            start(65,46)
            curve(53,42,49,32,55,25)
            curve(42,24,44,31,34,30)
            curve(10,26,6,56,22,72)
            curve(32,82,52,80,61,72)
            curve(66,75,74,75,78,71)
            curve(72,71,68,67,66,64)
            curve(74,54,76,45,73,37)
            curve(68,37,69,44,65,46)
            finish(silver)
            start(17,44)
            curve(20,36,39,45,55,67)
            curve(50,69,42,64,35,60)
            curve(36,65,40,68,40,71)
            curve(28,74,16,56,17,44)
            finish(cut)
            oval(cut,56,51,3.8)
            start(72,41)
            curve(62,34,60,27,64,18)
            curve(68,24,73,20,76,27)
            curve(80,23,85,27,89,22)
            curve(88,33,83,38,72,41)
            finish(red)
        case "little snitch","little snitch network monitor","little snitch mini":
            oval(steel,50,50,34)
            oval(cut,50,50,27)
            for i in 0...1 {
                rotated(CGFloat(i)*180) {
                    start(47,45)
                    curve(51,26,67,5,81,18)
                    curve(96,34,72,45,55,53)
                    finish(i == 0 ? red:silver)
                }
            }
            oval(cut,50,50,13)
            oval(silver,50,50,9)
        case "notchly","notchly preview":
            for x:CGFloat in [31,69] {
                oval(silver,x,29,13)
                oval(cut,x,29,8)
            }
            oval(silver,50,52,34,30)
            oval(cut,50,52,29,25)
            box(silver,20,38,60,5,2)
            for x:CGFloat in [26,54] {
                box(silver,x,39,20,14,6)
                line(cut,3,(x+6,47),(x+11,43))
            }
            oval(red,50,59,5,3.5)
            line(silver,3,(50,61),(50,65),(44,68))
            line(silver,3,(50,65),(56,68))
            for x:CGFloat in [22,78] {
                line(silver,3,(x-8,57),(x+8,59))
                line(silver,3,(x-6,65),(x+6,63))
            }
        case "adobe acrobat","adobe acrobat reader","acrobat distiller","adobe acrobat dc":
            start(52,41)
            curve(75,9,38,4,50,36)
            curve(61,74,102,64,76,53)
            curve(54,44,2,68,19,80)
            curve(30,89,44,54,52,41)
            finish(silver,6)
            if key == "acrobat distiller" {
                oval(red,73,71,8)
            } else {
                start(52,41)
                curve(75,9,38,4,50,36)
                finish(red,6)
            }
        case _ where key.hasPrefix("adobe photoshop"),"photoshop":
            line(silver,9,(21,72),(21,26),(35,26))
            start(35,26)
            curve(59,26,57,54,36,54)
            to(21,54)
            finish(silver,9)
            start(78,42)
            curve(57,34,50,51,70,56)
            curve(89,61,79,80,58,70)
            finish(red,8)
        case "microsoft word","microsoft powerpoint","microsoft excel":
            if key == "microsoft powerpoint" {
                oval(silver,53,49,32)
                face(cut,(50,16),(50,52),(86,52),(86,45),(57,45),(57,16))
            } else {
                box(silver,29,18,53,64,7)
                for y:CGFloat in [39,59] { line(cut,4,(30,y),(82,y)) }
                if key == "microsoft excel" { line(cut,4,(57,18),(57,82)) }
            }
            box(cut,10,26,49,49,8)
            box(red,14,30,41,41,6)
            switch key {
            case "microsoft word":
                line(silver,4.6,(21,41),(27,60),(34,43),(41,60),(48,41))
            case "microsoft excel":
                line(silver,5,(26,40),(43,61))
                line(silver,5,(43,40),(26,61))
            default:
                line(silver,5,(28,61),(28,40),(36,40))
                start(36,40)
                curve(48,40,47,53,36,53)
                to(28,53)
                finish(silver,5)
            }
        case "aircard":
            box(silver,13,25,74,50,9)
            box(cut,13,37,74,9,0)
            box(red,22,55,18,11,3)
        case "amphetamine":
            box(steel,16,16,57,65,13)
            box(cut,21,21,47,55,9)
            box(silver,26,26,37,45,5)
            oval(cut,65,62,24)
            oval(red,65,62,20)
            line(cut,5,(48,56),(82,68))
        case "anydesk":
            face(silver,(13,50),(40,23),(67,50),(40,77))
            line(red,9,(60,27),(83,50),(60,73))
        case "ardia":
            oval(red,49,26,11)
            start(15,76)
            to(15,53)
            curve(24,30,39,47,49,50)
            to(78,75)
            finish(steel)
            start(16,80)
            curve(36,71,55,34,72,41)
            curve(86,45,85,55,85,64)
            to(85,71)
            curve(85,77,80,81,73,81)
            finish(silver)
        case "belfry":
            line(silver,5,(22,70),(30,40),(26,16),(44,32),(56,32),(74,16),(70,40),(78,70))
            line(silver,5,(17,73),(35,69),(50,78),(65,69),(83,73))
            for x:CGFloat in [40,60] {
                line(red,6,(x-4,x == 40 ? 47:50),(x+4,x == 40 ? 50:47))
            }
        case "cc switch","claude code url handler","claude code":
            for i in 0..<12 {
                rotated(CGFloat(i)*30) {
                    line((1...3).contains(i) ? red:silver,8,(50,39),(50,i%2 == 0 ? 15:20))
                }
            }
            if key == "cc switch" { oval(red,50,50,7) }
        case _ where key.hasPrefix("cleanmymac"):
            box(silver,13,22,74,51,7)
            box(cut,19,28,62,35,3)
            line(steel,7,(50,73),(50,80))
            line(steel,6,(36,81),(64,81))
            line(red,9,(49,33),(72,54))
            line(silver,6,(61,42),(79,20))
            line(cut,3,(47,41),(62,55))
        case "cloakbrowser manager":
            for i in 0..<3 {
                rotated(CGFloat(i)*120) {
                    start(19,63)
                    curve(20,40,39,15,50,15)
                    curve(61,15,67,22,73,34)
                    finish(i == 2 ? red:silver,7)
                }
            }
            oval(steel,50,51,21)
            oval(cut,50,51,13)
            oval(red,50,51,8)
        case "clon1x":
            start(24,82)
            curve(9,67,24,39,36,32)
            to(21,37)
            curve(39,18,66,14,86,20)
            to(72,34)
            curve(84,15,48,30,38,47)
            curve(18,76,57,67,78,40)
            curve(65,64,49,72,38,71)
            to(49,77)
            curve(41,81,31,76,29,70)
            finish(silver)
            face(red,(51,45),(86,20),(76,39))
        case "draw.io","drawio":
            line(steel,6,(25,62),(50,32),(75,62))
            box(silver,36,15,28,23,5)
            box(silver,12,59,28,23,5)
            box(red,60,59,28,23,5)
        case "fsl backup":
            face(silver,(15,54),(27,29),(73,29),(85,54),(82,71),(18,71))
            face(cut,(26,49),(32,35),(68,35),(74,49))
            box(steel,19,68,12,10,3)
            box(steel,69,68,12,10,3)
            for x:CGFloat in [30,70] { line(red,6,(x-6,58),(x+6,58)) }
            line(cut,5,(44,64),(56,64))
        case "harp":
            rotated(-9) {
                box(steel,17,17,66,66,11)
                box(cut,23,23,54,46,6)
                line(silver,6,(35,36),(45,45),(35,54))
                line(red,5,(52,55),(64,55))
                oval(red,70,76,3)
            }
        case "langswitch":
            box(silver,16,16,68,68,12)
            box(cut,22,22,56,56,6)
            oval(silver,44,55,18)
            oval(cut,44,55,14)
            oval(silver,44,55,9,16)
            oval(cut,44,55,5,14)
            line(silver,3,(28,55),(60,55))
            line(red,5,(53,30),(70,30),(70,46))
            line(red,5,(59,41),(70,30))
        case "macshot":
            for i in 0...3 {
                rotated(CGFloat(i)*90) {
                    line(i == 1 ? red:silver,5,(16,32),(16,16),(32,16))
                }
            }
            oval(steel,50,50,27)
            for i in 0...5 {
                rotated(CGFloat(i)*60) {
                    line(cut,3,(38,27),(38,56))
                }
            }
            oval(red,50,50,12)
        case "minecraft","minecraft launcher":
            box(silver,17,19,25,24,1)
            box(silver,58,19,25,24,1)
            face(red,(41,43),(59,43),(59,52),(70,52),(70,83),(59,83),(59,73),(41,73),(41,83),(30,83),(30,52),(41,52))
        case "paper":
            face(silver,(15,26),(25,26),(25,60),(59,60),(59,84),(15,84))
            face(steel,(26,16),(84,16),(84,63),(62,63),(62,26),(26,26))
            box(red,15,16,10,10,1)
        case "pen":
            face(steel,(18,18),(82,18),(82,52),(50,86),(18,52))
            face(silver,(29,18),(71,18),(71,62),(50,86),(29,62))
            oval(red,50,45,9)
            line(cut,4,(50,53),(50,86))
        case "prefs editor":
            rotated(-10) {
                box(silver,20,16,49,66,6)
                for y:CGFloat in [30,39,48] { line(cut,3,(29,y),(48,y)) }
            }
            line(cut,16,(43,72),(75,30))
            line(red,10,(46,68),(78,26))
            line(silver,5,(42,74),(39,78))
        case "proton authenticator":
            for i in 0...1 {
                rotated(CGFloat(i)*180) {
                    start(19,50)
                    curve(19,33,33,19,50,19)
                    finish(i == 1 ? red:silver,13)
                    start(19,50)
                    curve(19,58,23,66,28,72)
                    finish(steel,13)
                }
            }
            oval(silver,50,47,10)
            line(silver,8,(50,49),(50,63))
        case "proton drive","protondrive":
            box(steel,15,22,32,28,6)
            box(steel,15,29,70,43,6)
            box(cut,11,34,78,40,9)
            box(silver,15,38,70,40,6)
            face(red,(39,61),(50,49),(61,61),(54,61),(54,69),(46,69),(46,61))
        case "proton mail","protonmail","proton mail uninstaller","proton mail bridge":
            face(silver,(16,24),(50,52),(84,24),(84,76),(16,76))
            line(cut,4,(17,40),(50,66),(83,40))
            face(red,(50,52),(84,24),(84,38),(50,64))
            if key.hasSuffix("uninstaller") {
                oval(cut,74,69,16)
                oval(red,74,69,13)
                line(silver,4,(67,69),(81,69))
            }
        case "proton pass for safari","proton pass","protonpass":
            rotated(45) {
                box(silver,18,24,49,49,9)
                box(cut,30,36,25,25,5)
                box(red,60,37,22,24,5)
            }
        case "protonvpn","proton vpn":
            line(silver,12,(82,28),(45,78),(18,21),(82,28))
            line(red,9,(18,21),(45,42),(57,42))
        default: return false
        }
        return true
    }
}
