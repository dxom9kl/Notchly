import CoreGraphics
import Foundation

@main
struct StudioGestureTests {
    static func main() throws {
        let blank = StudioPage(.init(width:720,height:480),scale:2)
        let a = CGPoint(x:320,y:220),b = CGPoint(x:420,y:260)
        for tool in StudioTool.allCases where ![.select,.crop,.eyedropper,.image].contains(tool) {
            var gesture = StudioGesture(page:blank,tool:tool,style:.initial(tool),selected:[],at:a,zoom:0.5)
            let first = gesture.update(a)
            if tool == .pen { precondition(first.layers[0].points.count == 1) }
            for i in 1...20 {
                _ = gesture.update(.init(x:a.x+CGFloat(i)*5,y:a.y+CGFloat(i)),pressure:CGFloat(i)/20)
            }
            let out = gesture.update(b,shift:tool.linear)
            let result = gesture.result(out)
            precondition(result.valid && result.layers.count == 1 && result.layers[0].tool == tool)
            if tool.linear { precondition(result.layers[0].points.last?.y == a.y) }
            if tool == .pen || tool == .marker { precondition(result.layers[0].points.count == 22) }
            if tool == .lens { precondition(result.layers[0].focus == a && result.layers[0].center == b) }
            if tool == .number { precondition(result.layers[0].focus == b && result.layers[0].center == a) }
            var edits = StudioEdits(blank)
            edits.set(result);edits.undo()
            precondition(edits.page == blank && edits.past.isEmpty)
            edits.redo()
            precondition(edits.page == result)
        }
        var sheet = blank
        let box = StudioLayer(.rectangle,.init(x:80,y:70,width:110,height:114))
        let circle = StudioLayer(.oval,.init(x:160,y:130,width:102,height:100))
        sheet.layers = [box,circle]
        precondition(!circle.hit(circle.box.origin,tolerance:0))
        let p = CGPoint(x:185,y:173)
        precondition(sheet.top(at:p,tolerance:1)?.id == circle.id)
        var shift = StudioGesture(page:sheet,tool:.select,style:.init(),selected:[box.id],at:p,zoom:2,shift:true)
        let shifted = shift.update(CGPoint(x:p.x+40,y:p.y+60),free:true)
        precondition(shift.selection.count == 2 && shifted.layers == sheet.layers.map { $0.moved(x:40,y:60) })
        var duplicate = StudioGesture(page:sheet,tool:.select,style:.init(),selected:[],at:p,zoom:1,copy:true)
        let copied = duplicate.update(.init(x:120,y:320))
        precondition(copied.layers.count == 3 && copied.layers[2].id != circle.id && copied.layers[1] == circle)
        var snapped = StudioGesture(page:sheet,tool:.select,style:.init(),selected:[],at:circle.center,zoom:1)
        let snap = snapped.update(.init(x:362,y:circle.center.y))
        precondition(snap.layers[1].box.midX == 360 && snapped.guide.vertical == 360)
        let unlocked = snapped.update(.init(x:362,y:circle.center.y),free:true)
        precondition(unlocked.layers[1].box.midX == 362)
        var selection = StudioGesture(page:sheet,tool:.select,style:.init(),selected:[],at:.zero,zoom:1)
        _ = selection.update(b)
        precondition(selection.selection.count == 2)
        for n in 0...3 {
            sheet.turns = n
            sheet.flipX = n % 2 == 0
            sheet.flipY = n % 3 == 0
            sheet.frame.kind = .window
            var crop = StudioGesture(page:sheet,tool:.crop,style:.init(),selected:[],at:CGPoint(x:30,y:40),zoom:0.6)
            let candidate = crop.update(CGPoint(x:511,y:377))
            let cropped = crop.result(candidate)
            precondition(cropped.layers == sheet.layers && cropped.crop.size == .init(width:481,height:337))
            let point = cropped.map.source(cropped.map.output(p))
            precondition(hypot(point.x-p.x,point.y-p.y) < 0.001)
        }
        for angle in [CGFloat(0),.pi/4,.pi/2,.pi,1.6 * .pi] {
            sheet.layers[0].angle = angle
            let corners = StudioHandle.positions(sheet.layers[0],zoom:1)
            var resize = StudioGesture(page:sheet,tool:.select,style:.init(),selected:[box.id],at:corners[2].1,zoom:1)
            let result = resize.update(CGPoint(x:corners[2].1.x+19,y:corners[2].1.y+25))
            let after = StudioHandle.positions(result.layers[0],zoom:1)
            precondition(hypot(after[0].1.x-corners[0].1.x,after[0].1.y-corners[0].1.y) < 0.001)
            var spin = StudioGesture(page:sheet,tool:.select,style:.init(),selected:[box.id],at:corners[4].1,zoom:1)
            let rotated = spin.update(.init(x:512,y:64),shift:true)
            precondition(abs(rotated.layers[0].angle.truncatingRemainder(dividingBy:.pi/2)) < 0.001)
        }
        print("StudioGestureTests passed: pen, figures, angle steps, selection, copy, snap, crop and rotation")
    }
}
