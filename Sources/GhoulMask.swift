import CoreGraphics

/// Artwork is drawn top to bottom on a 100 × 100 grid. The channels describe
/// metal, crimson enamel and cutouts. GhoulMetal supplies the common lighting.
struct GhoulMask {
    let c: CGContext
    let silver = CGColor(red:1,green:1,blue:1,alpha:1)
    let steel = CGColor(red:0.72,green:0.72,blue:0.72,alpha:1)
    let shadow = CGColor(red:0.55,green:0.55,blue:0.55,alpha:1)
    let red = CGColor(red:1,green:0,blue:0,alpha:1)
    let cut = CGColor(red:0,green:0,blue:0,alpha:1)
    func box(_ color: CGColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) {
        c.setFillColor(color)
        c.addPath(CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:radius,cornerHeight:radius,transform:nil))
        c.fillPath()
    }
    func oval(_ color: CGColor, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat? = nil) {
        let h = ry ?? rx
        c.setFillColor(color)
        c.fillEllipse(in:CGRect(x:x-rx,y:y-h,width:2*rx,height:2*h))
    }
    typealias Point = (CGFloat,CGFloat)
    func line(_ color: CGColor, _ width: CGFloat, _ points: Point...) {
        c.setStrokeColor(color)
        c.setLineWidth(width)
        c.addLines(between:points.map { CGPoint(x:$0.0,y:$0.1) })
        c.strokePath()
    }
    func face(_ color: CGColor, _ points: Point...) {
        c.setFillColor(color)
        c.addLines(between:points.map { CGPoint(x:$0.0,y:$0.1) })
        c.fillPath()
    }

    func rotated(_ degrees: CGFloat, _ draw: () -> Void) {
        c.saveGState()
        c.translateBy(x:50,y:50)
        c.rotate(by:degrees * .pi / 180)
        c.translateBy(x:-50,y:-50)
        draw()
        c.restoreGState()
    }

    func start(_ x: CGFloat, _ y: CGFloat) { c.move(to:CGPoint(x:x,y:y)) }
    func to(_ x: CGFloat, _ y: CGFloat) { c.addLine(to:CGPoint(x:x,y:y)) }
    func curve(_ a: CGFloat,_ b: CGFloat,_ d: CGFloat,_ e: CGFloat,_ x: CGFloat,_ y: CGFloat) {
        c.addCurve(to:CGPoint(x:x,y:y),control1:CGPoint(x:a,y:b),control2:CGPoint(x:d,y:e))
    }
    func finish(_ color: CGColor, _ width: CGFloat = 0) {
        if width == 0 {
            c.setFillColor(color)
            c.fillPath()
        } else {
            c.setLineWidth(width)
            c.setStrokeColor(color)
            c.strokePath()
        }
    }
}
