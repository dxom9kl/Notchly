import CoreGraphics

extension GhoulMask {
    func system(_ key: String) -> Bool {
        func screen() {
            box(silver,13,22,74,56,10)
            box(cut,19,28,62,44,5)
        }
        switch key {
        case "textedit":
            box(silver,18,16,50,68,7)
            line(cut,4,(28,31),(56,31))
            line(cut,4,(28,42),(48,42))
            line(cut,4,(28,53),(37,53))
            line(cut,19,(49,66),(78,30))
            face(cut,(37,81),(40,62),(55,74))
            face(silver,(42,75),(45,64),(52,70))
            line(red,12,(51,63),(79,29))
            line(cut,3,(68,33),(78,41))
        case "mail":
            box(silver,13,23,74,54,9)
            line(cut,4,(16,73),(41,51),(59,51),(84,73))
            line(cut,5,(15,28),(50,56),(85,28))
            oval(cut,50,53,11)
            oval(red,50,53,7.5)
        case "calendar":
            box(silver,17,20,66,63,8)
            box(cut,17,37,66,4,0)
            for x: CGFloat in [33,67] {
                line(cut,12,(x,18),(x,27))
                line(silver,6,(x,15),(x,27))
            }
            for x: CGFloat in [32,50,68] {
                box(cut,x-5,49,10,9,2)
                box(x == 50 ? red:cut,x-5,65,10,9,2)
            }
        case "notes":
            box(silver,20,15,60,70,8)
            box(red,20,15,60,17,7)
            box(red,20,24,60,9,0)
            box(cut,20,33,60,4,0)
            for y: CGFloat in [48,60,72] { line(cut,4,(31,y),(y == 72 ? 54:69,y)) }
        case "reminders":
            for y: CGFloat in [27,50,73] {
                oval(y == 27 ? red:silver,26,y,9)
                if y != 27 { oval(cut,26,y,5) }
                line(silver,7,(46,y),(79,y))
            }
        case "messages","ichat":
            oval(silver,50,47,37,30)
            let tail = CGMutablePath()
            tail.move(to:CGPoint(x:27,y:62))
            tail.addQuadCurve(to:CGPoint(x:21,y:83),control:CGPoint(x:31,y:75))
            tail.addQuadCurve(to:CGPoint(x:50,y:72),control:CGPoint(x:34,y:84))
            c.setFillColor(silver)
            c.addPath(tail)
            c.fillPath()
            for x: CGFloat in [34,50,66] { oval(x == 66 ? red:cut,x,47,5.5) }
        case "facetime":
            box(silver,13,25,50,50,11)
            face(silver,(68,40),(86,28),(86,72),(68,60))
            oval(red,26,38,5.5)
        case "photos":
            c.translateBy(x:50,y:50)
            for i in 0..<8 {
                oval(i == 1 ? red : (i.isMultiple(of:2) ? silver:steel),0,-23,7,14)
                c.rotate(by:.pi/4)
            }
        case "preview":
            box(silver,14,19,64,52,6)
            box(cut,19,24,54,42,3)
            oval(steel,48,33,5)
            face(silver,(19,60),(36,37),(51,56),(60,46),(73,61),(73,66),(19,66))
            line(cut,15,(66,65),(81,80))
            oval(cut,58,57,20)
            line(red,9,(68,67),(82,81))
            oval(silver,58,57,16)
            oval(cut,58,57,11)
        case "clock":
            oval(silver,50,50,36)
            oval(cut,50,50,31)
            c.saveGState()
            c.translateBy(x:50,y:50)
            for i in 0..<12 {
                line(steel,3,(0,-27),(0,i.isMultiple(of:3) ? -22:-26))
                c.rotate(by:.pi/6)
            }
            c.restoreGState()
            line(silver,5,(38,40),(50,50),(66,37))
            line(red,3,(50,50),(57,73))
            oval(red,50,50,4)
        case "books","ibooks":
            for _ in 0..<2 {
                let page = CGMutablePath()
                page.move(to:CGPoint(x:13,y:23))
                page.addQuadCurve(to:CGPoint(x:48,y:29),control:CGPoint(x:33,y:18))
                page.addLine(to:CGPoint(x:48,y:80))
                page.addQuadCurve(to:CGPoint(x:13,y:74),control:CGPoint(x:33,y:69))
                c.setFillColor(silver)
                c.addPath(page)
                c.fillPath()
                c.translateBy(x:100,y:0)
                c.scaleBy(x:-1,y:1)
            }
            face(red,(64,23),(75,21),(75,49),(69.5,44),(64,49))
        case "weather":
            oval(red,65,38,18)
            oval(cut,43,48,25)
            oval(cut,69,60,21)
            oval(silver,43,48,21)
            oval(silver,69,60,17)
            oval(silver,28,62,15)
            box(silver,28,50,41,27,0)
        case "tv","apple tv":
            screen()
            face(red,(43,36),(65,50),(43,64))
        case "maps":
            face(steel,(15,29),(35,18),(35,71),(15,82))
            face(silver,(39,18),(61,28),(61,82),(39,71))
            face(steel,(65,28),(85,17),(85,71),(65,82))
            face(cut,(21,47),(76,24),(53,79),(45,55))
            face(red,(33,46),(68,32),(54,67),(49,51))
        case "activity monitor":
            screen()
            line(red,4.5,(24,52),(34,52),(41,40),(50,65),(58,35),(65,52),(76,52))
        case "quicktime player","quicktime":
            oval(silver,47,47,32)
            oval(cut,47,47,24)
            face(silver,(40,35),(60,47),(40,59))
            face(red,(53,60),(67,60),(87,84),(73,84))
        case "xcode","xcode-beta":
            line(steel,4,(18,43),(18,19),(30,19))
            line(steel,4,(58,81),(82,81),(82,57))
            line(red,12,(26,76),(59,37))
            face(silver,(32,24),(48,17),(60,19),(85,40),(73,54),(49,31))
            line(cut,3,(65,47),(78,33))
        default: return false
        }
        return true
    }
}
