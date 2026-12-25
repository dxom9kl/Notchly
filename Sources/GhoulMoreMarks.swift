import CoreGraphics

extension GhoulMask {
    func more(_ key: String) -> Bool {
        func quad(_ x: CGFloat,_ y: CGFloat,_ endX: CGFloat,_ endY: CGFloat) {
            c.addQuadCurve(to:CGPoint(x:endX,y:endY),control:CGPoint(x:x,y:y))
        }
        func arc(_ color: CGColor, _ width: CGFloat, _ r: CGFloat, _ start: CGFloat, _ end: CGFloat, at center: Point = (50,50)) {
            c.setStrokeColor(color)
            c.setLineWidth(width)
            c.addArc(center:CGPoint(x:center.0,y:center.1),radius:r,startAngle:start * .pi / 180,endAngle:end * .pi / 180,clockwise:false)
            c.strokePath()
        }
        switch key {
        case "phone":
            start(19,21)
            curve(0,43,57,100,79,81)
            to(86,73)
            quad(89,69,84,66)
            to(68,56)
            quad(65,54,61,56)
            to(54,62)
            quad(43,57,38,46)
            to(44,39)
            quad(46,35,44,32)
            to(34,16)
            quad(31,11,27,14)
            finish(silver)
            line(red,5,(62,63),(77,73))
        case "photo booth","photobooth":
            box(silver,24,14,52,72,5)
            box(cut,29,18,42,29,3)
            box(cut,29,53,42,29,3)
            for y: CGFloat in [30,65] {
                oval(y == 30 ? silver:red,50,y,8)
                oval(y == 30 ? silver:red,50,y+15,14,7)
            }
            box(steel,24,47,52,6,0)
            box(steel,24,82,52,4,2)
            for x: CGFloat in [16,84] {
                for y: CGFloat in [20,36,52,68] { box(steel,x-3,y,6,9,1) }
            }
        case "podcasts":
            for radius: CGFloat in [33,21] {
                arc(silver,6,radius,120,420,at:(50,46))
            }
            oval(red,50,45,9)
            line(red,11,(50,65),(50,81))
            oval(red,50,64,8,7)
        case "print center","printcenter":
            box(steel,28,16,44,16,3)
            box(silver,13,35,74,34,8)
            oval(red,74,45,5)
            box(cut,23,54,54,16,3)
            box(silver,28,59,44,25,3)
            for y: CGFloat in [67,75] { line(cut,3,(36,y),(64,y)) }
        case "screen sharing","screensharing":
            box(steel,14,20,45,38,6)
            box(cut,19,25,35,28,2)
            box(red,41,20,45,38,6)
            box(cut,46,25,35,28,2)
            oval(cut,50,45,18)
            oval(silver,50,45,13)
            line(cut,9,(28,61),(72,61))
            box(silver,25,62,50,18,9)
        case "screenshot","grab":
            for angle: CGFloat in [0,90,180,270] {
                rotated(angle) { line(steel,5,(16,32),(16,16),(32,16)) }
            }
            box(silver,23,37,54,31,6)
            box(silver,38,30,24,13,4)
            oval(cut,50,51,13)
            oval(red,50,51,8)
        case "script editor","applescript editor":
            rotated(-45) {
                box(silver,30,26,40,48,2)
                box(steel,30,21,49,10,5)
                box(steel,21,69,49,10,5)
                for y: CGFloat in [39,50,61] { line(y == 50 ? red:cut,4,(38,y),(y == 61 ? 52:62,y)) }
            }
        case "siri","siri ai":
            let count = key == "siri" ? 3:2
            for i in 0..<count {
                rotated(180*CGFloat(i)/CGFloat(count)) {
                    c.setLineWidth(6)
                    c.setStrokeColor(i == 0 ? red : (i == 1 ? silver:steel))
                    c.strokeEllipse(in:CGRect(x:16,y:35,width:68,height:30))
                }
            }
            oval(red,50,50,6)
        case "stickies":
            box(steel,14,23,42,42,6)
            box(red,44,15,42,42,6)
            box(cut,27,34,49,50,9)
            box(silver,31,38,41,46,5)
            for y: CGFloat in [51,60,69] { line(cut,3,(40,y),(y == 69 ? 54:63,y)) }
        case "stocks":
            for x: CGFloat in [29,50,71] { line(steel,2,(x,18),(x,82)) }
            line(cut,13,(14,69),(34,48),(50,58),(71,31),(85,21))
            line(silver,7,(14,69),(34,48),(50,58),(71,31),(85,21))
            oval(cut,71,31,12)
            oval(red,71,31,8)
        case "system information","system profiler":
            box(steel,23,50,54,35,6)
            box(cut,29,55,42,25,2)
            line(silver,6,(24,53),(50,20),(76,53))
            line(silver,4,(27,34),(73,34))
            oval(cut,50,21,13)
            oval(silver,50,21,10)
            oval(cut,50,21,5)
            oval(red,50,66,6)
            line(red,6,(50,68),(50,73))
        case "time machine","timemachine":
            arc(silver,7,32,180,504,at:(52,50))
            line(silver,6,(12,36),(20,50),(33,40))
            line(red,6,(52,30),(52,50),(65,60))
        case "tips":
            oval(silver,50,39,26)
            box(silver,36,49,28,20,5)
            line(cut,5,(40,40),(50,48),(60,40))
            line(cut,5,(50,48),(50,69))
            line(red,6,(39,74),(61,74))
            line(steel,6,(44,83),(56,83))
        case "voicememos","voice memos":
            let heights: [CGFloat] = [4,10,20,13,29,35,18,9,23,13,6,10,4]
            for (i,h) in heights.enumerated() {
                let x = 14 + 6*CGFloat(i)
                line(i < 6 ? red:silver,4,(x,50-h),(x,50+h))
            }
        case "voiceover utility","voiceoverutility":
            arc(silver,5,34,140,430)
            oval(silver,50,31,7)
            line(silver,6,(32,41),(50,45),(68,41))
            line(silver,7,(50,45),(50,55))
            line(silver,6,(43,69),(50,54),(58,69))
            oval(cut,27,71,18)
            oval(red,27,71,14)
            face(cut,(20,68),(23,68),(28,64),(28,78),(23,74),(20,74))
            arc(cut,2,6,-45,45,at:(28,71))
        case "windows app","microsoft remote desktop":
            for x: CGFloat in [18,52] {
                for y: CGFloat in [18,52] { box(x == 18 && y == 52 ? red:silver,x,y,30,30,3) }
            }
        case "wine stable","wine","wine staging","wine devel":
            rotated(-20) {
                start(29,16)
                to(71,16)
                curve(85,77,15,77,29,16)
                finish(silver)
                oval(red,50,38,16,17)
                box(red,34,21,32,14,1)
                line(silver,5,(50,59),(50,84))
                oval(silver,50,84,16,3)
            }
        case "zed","zed preview":
            line(silver,6,(18,62),(18,18),(82,18),(41,59),(58,59))
            line(silver,6,(82,38),(82,82),(18,82),(59,41))
            line(red,5,(33,50),(33,33),(50,33))
            line(steel,5,(68,50),(68,68),(50,68))
        case "zen","zen browser","zen twilight":
            for r: CGFloat in [34,23,12] { arc(r == 12 ? red:silver,6,r,0,360) }
        case "speedtest","speedtest by ookla":
            arc(silver,9,31,135,405,at:(50,54))
            line(red,7,(50,54),(69,35))
            oval(red,50,54,5)
        case "surge","surge 5","surge 6":
            let heights: [CGFloat] = [7,15,22,22,15,7]
            for (i,h) in heights.enumerated() {
                let x = 15 + CGFloat(i)*14
                let mid = 50 + (2.5-CGFloat(i))*7
                line(i >= 4 ? red:silver,9,(x,mid-h),(x,mid+h))
            }
        case "rustdesk":
            for angle: CGFloat in [0,180] {
                let color = angle == 0 ? silver:red
                rotated(angle) {
                    arc(color,12,30,156,273)
                    face(color,(47,10),(61,20),(47,30))
                }
            }
        case "termius":
            for angle: CGFloat in [0,180] {
                rotated(angle) {
                    arc(silver,6,19,180,360,at:(50,35))
                    arc(silver,6,15,270,450,at:(69,50))
                }
            }
            line(silver,5,(36,42),(47,50),(36,58))
            line(red,5,(51,58),(63,58))
        case "qbittorrent":
            arc(steel,4,35,0,360)
            arc(silver,4,10,0,360,at:(36,50))
            line(silver,4,(46,40),(46,70))
            arc(red,4,10,0,360,at:(64,50))
            line(red,4,(54,30),(54,60))
        case "steam++","watt toolkit":
            for i in 0..<8 { rotated(45*CGFloat(i)) { box(steel,44,15,12,14,2) } }
            oval(silver,50,50,28)
            oval(cut,50,50,21)
            line(red,7,(39,50),(61,50))
            line(red,7,(50,39),(50,61))
        case "runcatneo","runcat neo","runcat":
            start(13,72)
            curve(23,58,33,46,43,36)
            to(55,16)
            to(61,30)
            to(74,18)
            to(74,36)
            curve(95,51,88,65,61,65)
            to(73,78)
            curve(78,87,68,85,61,82)
            to(37,71)
            curve(19,84,10,89,13,72)
            finish(silver)
            oval(cut,59,43,4,6)
            oval(cut,72,42,4,6)
            line(red,5,(33,47),(53,65))
        case "qiuchenappstore":
            line(silver,10,(23,78),(58,21))
            line(silver,10,(43,21),(78,78))
            line(cut,16,(14,62),(56,62))
            line(red,10,(14,62),(56,62))
            line(silver,10,(69,62),(86,62))
        default: return false
        }
        return true
    }
}
