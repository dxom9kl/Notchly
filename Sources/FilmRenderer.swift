import AppKit

/// One compositor for paused frames, playback, MP4, GIF and posters. All
/// overlay positions are normalized in the original source, top-left origin.
/// Decorations are baked once per configuration and reused for every frame.
final class FilmRenderer {
    let edit:FilmEdit
    let signals:FilmSignals
    let source:CGSize
    let output:CGSize
    let art:CGRect
    let canvas:CGRect
    let silhouette:CGPath
    let duration:Double
    private let base:CGImage?
    private let visual:[FilmBlock]
    init?(edit:FilmEdit,signals:FilmSignals,source:CGSize,output:CGSize,duration:Double) {
        guard source.studioAllowed,output.studioAllowed,edit.valid(duration) else { return nil }
        let theme = edit.style,style = theme.frame
        let layout = style.layout(edit.crop.using(source).size)
        let sx = output.width/layout.size.width,sy = output.height/layout.size.height
        let rect = layout.art.applying(.init(scaleX:sx,y:sy))
        let surface = CGRect(origin:.zero,size:output)
        let tab = layout.title*sy
        let body = CGRect(x:rect.minX,y:rect.minY-tab,width:rect.width,height:rect.height+tab)
        let radius = style.kind == .plain ? 0:style.radius*min(body.width,body.height)
        let path = StudioCanvas.round(body,radius)
        self.edit = edit;self.signals = signals;self.source = source;self.output = output
        self.art = rect;self.canvas = surface;self.silhouette = path;self.duration = duration
        visual = edit.blocks.filter { !$0.effect.changesTime && $0.effect != .zoom }
        if style.kind != .plain,let c = StudioRaster.context(output) {
            c.translateBy(x:0,y:output.height);c.scaleBy(x:1,y:-1)
            if let solid = theme.backdrop {
                c.setFillColor(StudioRaster.color(solid));c.fill(surface)
            } else {
                let custom = theme.wallpaper.flatMap { StudioRaster.image($0,maxSide:Int(max(output.width,output.height))) }
                let blurred = custom.flatMap { StudioRaster.blur($0,radius:style.blur*sy) }
                StudioPaint.background(style,custom:blurred ?? custom,size:output,in:c)
            }
            c.saveGState()
            if style.shadow > 0 {
                c.setShadow(offset:.init(width:0,height:-rect.height*0.022),blur:min(135,rect.height*0.055),
                            color:CGColor(gray:0,alpha:style.shadow))
            }
            c.setFillColor(StudioRaster.color(style.dark ? 0x181822:0xfafafd));c.addPath(path);c.fillPath()
            c.restoreGState()
            if tab > 0 {
                let dia = min(tab*0.33,body.width/12)
                for (i,color) in [UInt32(0xff6058),0xffbe44,0x2ac943].enumerated() {
                    c.setFillColor(StudioRaster.color(color))
                    c.fillEllipse(in:.init(x:body.minX+dia*(1.3+CGFloat(i)*1.55),y:body.minY+(tab-dia)/2,width:dia,height:dia))
                }
            }
            base = c.makeImage()
        } else { base = nil }
    }
    func transform(at t:Double) -> CGAffineTransform {
        let view = edit.viewport(at:t,signals:signals)
        let kx = art.width/view.width,ky = art.height/view.height
        return .init(a:kx,b:0,c:0,d:ky,tx:art.minX-view.minX*kx,ty:art.minY-view.minY*ky)
    }
    func image(_ input:CGImage,camera:CGImage? = nil,at t:Double) -> CGImage? {
        guard let c = StudioRaster.context(output) else { return nil }
        draw(input,camera:camera,at:t,in:c)
        return c.makeImage()
    }
    func draw(_ input:CGImage,camera:CGImage? = nil,at t:Double,in c:CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        let style = edit.style
        c.translateBy(x:0,y:output.height);c.scaleBy(x:1,y:-1)
        c.interpolationQuality = .medium
        c.setFillColor(CGColor(gray:0,alpha:1));c.fill(canvas)
        if let base { StudioRaster.draw(base,in:canvas,on:c) }
        let projection = transform(at:t)
        let destination = CGRect.filmUnit.applying(projection)
        let active = visual.filter { $0.start <= t && t < $0.end }
        c.saveGState()
        c.addPath(silhouette);c.clip();c.clip(to:art)
        StudioRaster.draw(input,in:destination,on:c)
        // Render filled masks last. A later blur must not re-expose any part
        // of an earlier solid mask by sampling the unredacted input.
        for solid in [false,true] {
            for mask in active where mask.effect == .mask && (mask.cover == .solid) == solid {
                cover(mask,input,projection,t,c)
            }
        }
        pointer(t,projection,c)
        c.restoreGState()
        if style.frame.kind != .plain,style.frame.border > 0 {
            c.setLineWidth(max(0.4,style.frame.border*art.width/max(1,source.width)))
            c.setStrokeColor(CGColor(gray:1,alpha:0.36));c.addPath(silhouette);c.strokePath()
        }
        if let camera,style.camera { webcam(camera,t,c) }
        for text in active where text.effect == .title || (text.effect == .caption && style.subtitles) {
            title(text,t,c)
        }
        if style.keys,let event = signals.key(t) { key(event,t,c) }
    }
    private func cover(_ item:FilmBlock,_ source:CGImage,_ tr:CGAffineTransform,_ time:Double,_ c:CGContext) {
        let patch = item.area.applying(tr).integral
        guard !patch.intersection(art).isEmpty else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.setAlpha(item.power(time))
        if item.cover != .solid,let part = source.cropping(to:item.area.using(source.studioSize).integral),
           let hidden = StudioRaster.blur(part,radius:max(6,min(100,item.size*CGFloat(source.height)*0.6)),pixels:item.cover == .pixels) {
            StudioRaster.draw(hidden,in:patch,on:c)
        } else {
            c.setFillColor(StudioRaster.color(item.color));c.fill(patch)
        }
    }
    private func title(_ item:FilmBlock,_ t:Double,_ c:CGContext) {
        guard !item.content.isEmpty else { return }
        let box = item.area.using(art.size).offsetBy(dx:art.minX,dy:art.minY)
        let font = max(3,item.size*art.height)
        c.saveGState()
        defer { c.restoreGState() }
        c.setAlpha(item.power(t))
        if item.matte != .none {
            let radius = item.matte == .pill ? min(box.height/2,font*0.8):max(1,font*0.18)
            c.addPath(StudioCanvas.round(box,radius));c.setFillColor(StudioRaster.color(item.background,0.83));c.fillPath()
        }
        var style = StudioStyle.initial(.text)
        style.font = item.font;style.fontSize = font;style.color = item.color;style.bold = item.bold
        style.italic = item.italic;style.textStroke = item.edge
        style.alignment = [.left,.center,.right][max(0,min(2,item.align))]
        let inset = min(box.width*0.055,font*0.36)
        StudioCanvas.text(item.content,style:style,in:box.insetBy(dx:inset,dy:0),on:c,centered:true)
    }
    private func key(_ event:FilmLabel,_ t:Double,_ c:CGContext) {
        let shade = edit.style.keyboardDark
        let font = max(6,art.height*0.032)
        let w = min(art.width*0.6,font*CGFloat(max(4,event.label.count+2)))
        let h = font*1.78
        let y = edit.style.keyTop ? art.minY+font*0.92:art.maxY-font*0.92-h
        let box = CGRect(x:art.midX-w/2,y:y,width:w,height:h)
        c.saveGState()
        defer { c.restoreGState() }
        c.setAlpha(min(1,max(0,(1.35-t+event.t)*5)))
        c.addPath(StudioCanvas.round(box,font*0.41))
        c.setFillColor(CGColor(gray:shade ? 0.06:0.99,alpha:0.92));c.fillPath()
        c.addPath(StudioCanvas.round(box.insetBy(dx:0.5,dy:0.5),font*0.41))
        c.setLineWidth(max(0.6,font*0.04));c.setStrokeColor(CGColor(gray:shade ? 1:0,alpha:0.25));c.strokePath()
        var ink = StudioStyle.initial(.text)
        ink.color = shade ? 0xffffff:0x131318;ink.fontSize = font;ink.alignment = .center
        StudioCanvas.text(event.label,style:ink,in:box,on:c,centered:true)
    }
    func lens(at time:Double) -> CGRect {
        let s = edit.style
        let entry = signals.camera(time)
        let anchor = s.cameraPos ?? entry?.center ?? CGPoint(x:0.84,y:0.8)
        let shrink = s.shrink ? max(0.64,1/sqrt(edit.focus(at:time,signals:signals).1)):1
        let factor = s.cameraPos == nil ? entry?.size ?? s.cameraSize:s.cameraSize
        let edge = factor*min(canvas.width,canvas.height)*shrink
        let w = min(canvas.width,edge*(s.face == .wide ? 1.6:1))
        let h = min(canvas.height,edge*(s.face == .portrait ? 1.5:1))
        return CGRect(x:min(canvas.width-w,max(0,anchor.x*canvas.width-w/2)),
                      y:min(canvas.height-h,max(0,anchor.y*canvas.height-h/2)),width:w,height:h)
    }
    private func webcam(_ image:CGImage,_ time:Double,_ c:CGContext) {
        let rect = lens(at:time),s = edit.style
        let path = StudioCanvas.round(rect,min(rect.width,rect.height)*(s.face == .circle ? 0.5:0.14))
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-rect.height*0.024),blur:rect.height*0.065,color:CGColor(gray:0,alpha:0.45))
        c.setFillColor(CGColor(gray:0.1,alpha:1));c.addPath(path);c.fillPath();c.restoreGState()
        c.saveGState();c.addPath(path);c.clip()
        let scale = max(rect.width/CGFloat(image.width),rect.height/CGFloat(image.height))
        let w = CGFloat(image.width)*scale,h = CGFloat(image.height)*scale
        if s.mirror { c.translateBy(x:rect.midX*2,y:0);c.scaleBy(x:-1,y:1) }
        StudioRaster.draw(image,in:.init(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h),on:c)
        c.restoreGState()
        c.setLineWidth(max(1,rect.height*0.012))
        c.setStrokeColor(CGColor(gray:1,alpha:0.65));c.addPath(path);c.strokePath()
    }
    private func pointer(_ t:Double,_ tr:CGAffineTransform,_ c:CGContext) {
        let s = edit.style
        let radius = min(art.width,art.height)*0.021*s.size
        if s.click != .none,let click = signals.click(t) {
            let p = click.position.applying(tr)
            let fraction = min(1,max(0,(t-click.t)/0.62))
            let r = radius*(s.click == .ripple ? 0.55+3.1*sqrt(fraction):1.68)
            let ring = CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)
            c.setFillColor(StudioRaster.color(s.accent,(1-fraction)*0.28));c.fillEllipse(in:ring)
            c.setStrokeColor(StudioRaster.color(s.accent,1-fraction));c.setLineWidth(radius*0.14);c.strokeEllipse(in:ring)
        }
        guard s.cursor != .hidden,var cursor = signals.pointer(t,smooth:s.smooth) else { return }
        var opacity = CGFloat(1)
        if s.idle { opacity = min(1,max(0,(1.8-(t-cursor.t))*4)) }
        if s.typing,signals.key(t) != nil { opacity = 0 }
        if s.loop,t > edit.end-0.45,let first = signals.points.first {
            let k = FilmEase.smooth.value((t-edit.end+0.45)/0.45)
            cursor.position = cursor.position.toward(first.position,k);opacity = 1
        }
        guard opacity > 0 else { return }
        let p = cursor.position.applying(tr)
        let prev = signals.pointer(t-0.045,smooth:s.smooth)?.position.applying(tr) ?? p
        let tilt = s.tilt ? min(0.28,max(-0.28,(p.x-prev.x)/max(32,art.width*0.12))):0
        let r = cursor.pressed ? radius*0.82:radius
        if s.trail {
            for i in stride(from:3,through:1,by:-1) {
                mark(p.toward(prev,CGFloat(i)*0.2),r,tilt,opacity*0.09,c)
            }
        }
        mark(p,r,tilt,opacity,c)
    }
    private func mark(_ p:CGPoint,_ r:CGFloat,_ tilt:CGFloat,_ opacity:CGFloat,_ c:CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x:p.x,y:p.y);c.rotate(by:tilt);c.scaleBy(x:r,y:r);c.setAlpha(opacity)
        c.setShadow(offset:.init(width:0,height:-1),blur:2,color:CGColor(gray:0,alpha:0.38))
        c.setLineJoin(.round)
        let pointer = edit.style.cursor
        c.setFillColor(StudioRaster.color(pointer == .arrow ? 0x101014:edit.style.accent))
        c.setStrokeColor(CGColor(gray:1,alpha:0.98));c.setLineWidth(0.105)
        if pointer == .arrow {
            c.move(to:.zero)
            for point in [CGPoint(x:0.02,y:1.7),.init(x:0.45,y:1.28),.init(x:0.82,y:2.02),
                          .init(x:1.12,y:1.86),.init(x:0.76,y:1.12),.init(x:1.42,y:1.1)] { c.addLine(to:point) }
            c.closePath();c.drawPath(using:.fillStroke)
        } else {
            let d:CGFloat = pointer == .spot ? 0.55:0.93
            c.addEllipse(in:CGRect(x:-d,y:-d,width:d*2,height:d*2))
            c.drawPath(using:pointer == .spot ? .fillStroke:.stroke)
        }
    }
}
