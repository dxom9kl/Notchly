import CoreGraphics

extension GhoulMask {
    func apps(_ key: String) -> Bool {
        switch key {
        case "antigravity","google antigravity": antigravity()
        case "rscode": rscode()
        case "devin","windsurf": devin()
        case "orbstack": orbStack()
        case "adspower global","adspower": adsPower()
        case "figma","figma beta": figma()
        case "zoom.us","zoom","zoom workplace": zoom()
        case "whatsapp","whatsapp beta","whatsapp business": whatsApp()
        case "obs","obs studio": obs()
        case "vlc": vlc()
        case "steam inventory value":
            line(steel,8,(35,30),(15,50),(35,70))
            line(red,8,(65,30),(85,50),(65,70))
            face(silver,(28,50),(50,28),(72,50),(50,72))
        case "sketch": sketch()
        case "parallels desktop","parallels desktop lite": parallels()
        case "slack","slack beta": slack()
        case "notion": notion()
        default: return false
        }
        return true
    }

    private func antigravity() {
        start(50,16)
        curve(29,16,33,61,15,77)
        curve(11,81,16,85,21,81)
        curve(37,71,36,52,50,52)
        curve(64,52,63,71,79,81)
        curve(84,85,89,81,85,77)
        curve(67,61,71,16,50,16)
        finish(silver)
        start(50,16)
        curve(61,16,65,28,69,42)
        curve(59,28,41,38,28,53)
        curve(33,34,36,16,50,16)
        finish(red)
    }

    private func rscode() {
        c.saveGState()
        c.translateBy(x:50,y:50)
        c.rotate(by:0.19)
        box(silver,-20,-32,40,64,13)
        box(cut,-11,-18,8,13,4)
        box(red,2,-18,8,13,4)
        c.restoreGState()
    }

    private func devin() {
        start(20,22)
        to(35,13)
        to(50,22)
        to(50,31)
        curve(50,37,56,40,61,37)
        to(69,32.5)
        to(84,41)
        to(84,59)
        to(69,67.5)
        to(61,63)
        curve(56,60,50,63,50,69)
        to(50,78)
        to(35,87)
        to(20,78)
        to(20,61)
        to(35,52.5)
        to(43,57)
        curve(48,60,54,56,54,50)
        curve(54,44,48,40,43,43)
        to(35,47.5)
        to(20,39)
        finish(silver)
        face(red,(58,39),(69,32.5),(84,41),(84,59),(69,67.5),(58,61))
    }

    private func orbStack() {
        oval(steel,50,50,36)
        start(20,51)
        curve(18,26,46,10,66,25)
        curve(45,19,29,30,20,51)
        finish(silver)
        start(24,66)
        curve(43,82,74,67,79,41)
        curve(87,75,47,95,24,66)
        finish(red)
    }

    private func adsPower() {
        face(silver, (21,14),(49,35),(49,64),(21,42))
        face(red, (21,58),(79,14),(79,42),(21,86))
        face(steel, (57,40),(80,58),(80,86),(57,68))
        face(shadow, (31,50),(49,36),(49,64))
        face(silver, (57,40),(70,50),(57,60))
    }

    private func figma() {
        oval(silver,37,24.5,11.5)
        face(silver, (37,13),(49,13),(49,36),(37,36))
        oval(steel,63,24.5,11.5)
        face(steel, (51,13),(63,13),(63,36),(51,36))
        oval(steel,37,50,11.5)
        face(steel, (37,38.5),(49,38.5),(49,61.5),(37,61.5))
        oval(red,63,50,11.5)
        oval(silver,37,75,12)
        face(silver, (37,63),(49,63),(49,75),(37,75))
    }

    private func zoom() {
        start(15,30)
        to(47,30)
        curve(56,30,61,35,61,44)
        to(61,70)
        to(29,70)
        curve(20,70,15,65,15,56)
        finish(silver)
        start(65,43)
        to(82,31)
        curve(84,30,86,31,86,34)
        to(86,66)
        curve(86,69,84,70,82,69)
        to(65,57)
        finish(red)
    }

    private func whatsApp() {
        oval(silver,51,49,35)
        face(silver,(21,66),(15,85),(39,79))
        oval(cut,51,49,29)
        face(cut,(27,64),(24,77),(39,72))
        start(37,32)
        curve(31,35,31,42,34,48)
        curve(39,58,51,68,60,68)
        curve(65,68,70,64,69,59)
        to(59,54)
        to(54,59)
        curve(49,57,44,52,41,46)
        to(45,41)
        to(41,32)
        finish(red)
    }

    private func obs() {
        oval(silver,50,50,36)
        oval(cut,50,50,32)
        for i in 0..<3 {
            rotated(CGFloat(i)*120) {
                start(51,51)
                to(34,44)
                curve(30,36,32,25,42,20)
                curve(26,34,48,57,63,39)
                finish(i == 1 ? red:silver)
            }
        }
    }

    private func vlc() {
        start(13,80)
        to(20,63)
        to(80,63)
        to(87,80)
        curve(87,83,85,84,82,84)
        to(18,84)
        curve(15,84,13,83,13,80)
        finish(red)
        start(23,67)
        to(44,17)
        curve(45,14,55,14,56,17)
        to(77,67)
        curve(69,81,31,81,23,67)
        finish(silver)
        start(31,48)
        to(36,36)
        curve(40,40,60,40,64,36)
        to(69,48)
        curve(62,55,38,55,31,48)
        finish(red)
        start(40,26)
        to(44,17)
        curve(45,14,55,14,56,17)
        to(60,26)
        curve(57,29,43,29,40,26)
        finish(red)
    }

    private func sketch() {
        face(silver, (14,41),(29,21),(50,18),(71,21),(86,41))
        face(shadow, (14,41),(29,21),(30,41))
        face(steel, (86,41),(71,21),(70,41))
        face(red, (32,41),(50,19),(68,41))
        face(silver, (33,44),(67,44),(50,83))
        face(steel, (14,44),(30,44),(47,81))
        face(shadow, (86,44),(70,44),(53,81))
    }

    private func parallels() {
        box(steel,13,21,59,43,5)
        box(cut,17,25,51,35,2)
        box(silver,24,30,63,46,5)
        box(cut,28,34,55,38,2)
        box(red,42,40,9,26,1)
        box(red,60,40,9,26,1)
    }

    private func slack() {
        for i in 0..<4 {
            rotated(CGFloat(i)*90) {
                let color:CGColor = [red,silver,steel,silver][i]
                box(color,16,34,32,14,7)
                oval(color,41,23,7)
                face(color, (41,23),(48,23),(48,30),(41,30))
            }
        }
    }

    private func notion() {
        face(silver,(15,21),(66,16),(85,28),(85,79),(32,84),(15,70))
        face(cut,(19,26),(33,35),(81,31),(81,75),(34,80),(19,68))
        face(shadow,(19,26),(30,35),(30,77),(19,68))
        face(silver,(39,41),(52,40),(68,62),(68,41),(64,40),(64,37),(77,36),
              (77,39),(73,41),(73,70),(65,72),(48,49),(48,69),(52,70),(52,73),
              (39,74),(39,71),(43,69),(43,45),(39,44))
        face(red,(24,23),(65,19),(77,27),(34,31))
    }
}
