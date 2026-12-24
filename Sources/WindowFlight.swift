import AppKit
import SwiftUI

/// A click-through rendering of the requested action. It never resizes the real
/// window. Only the outline is antialiased, to avoid transparent seams in the mesh.
struct WindowFlight:View,Animatable {
    let image:NSImage
    let from,to,area:CGRect
    let mode:WindowMinimize
    let edge:DockEdge
    var progress:CGFloat
    var animatableData:CGFloat { get { progress } set { progress = newValue } }
    var body:some View {
        Canvas { graphics,_ in
            guard let plan = WindowFlightPlan(from:from,to:to,area:area,mode:mode,edge:edge,progress:progress),
                  plan.opacity > 0 else { return }
            let img = graphics.resolve(Image(nsImage:image))
            graphics.opacity = plan.opacity
            if plan.blur > 0.1 { graphics.addFilter(.blur(radius:plan.blur)) }
            graphics.drawLayer { layer in
                var outline = Path()
                outline.move(to:plan.section(0).first)
                for i in 1...plan.count { outline.addLine(to:plan.section(i).first) }
                for i in (0...plan.count).reversed() { outline.addLine(to:plan.section(i).second) }
                outline.closeSubpath()
                layer.clip(to:outline)
                func piece(_ triangle:WindowFlightPlan.Triangle) {
                    var part = layer
                    var shape = Path()
                    shape.move(to:triangle.a)
                    shape.addLine(to:triangle.b)
                    shape.addLine(to:triangle.c)
                    shape.closeSubpath()
                    part.clip(to:shape,style:FillStyle(antialiased:false))
                    part.concatenate(triangle.transform)
                    part.draw(img,in:CGRect(x:0,y:0,width:1,height:1))
                }
                for i in 0..<plan.count {
                    let triangles = plan.triangles(i)
                    piece(triangles.0)
                    piece(triangles.1)
                }
            }
        }.allowsHitTesting(false)
    }
}
