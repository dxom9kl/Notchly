import AppKit

/// Reusable, immutable input to a draw. Filtered photos are prepared off the UI
/// thread. Moving, selecting and resizing a layer never re-runs Vision.
struct StudioCanvas {
    var image: CGImage
    var assets: [UUID:CGImage] = [:]
    var background: CGImage?
    func prepared(_ page:StudioPage) -> Self? {
        guard page.valid,let photo = StudioRaster.corrected(image,page.correction) else { return nil }
        var scene = self
        scene.image = photo
        if let key = page.frame.custom,let custom = assets[key] {
            guard let bg = StudioRaster.blur(custom,radius:page.frame.blur) else { return nil }
            scene.background = bg
        } else { scene.background = nil }
        return scene
    }
    func render(_ page:StudioPage,scale:CGFloat = 1) -> CGImage? {
        guard let canvas = prepared(page) else { return nil }
        return canvas.renderPrepared(page,scale:scale)
    }
    func renderPrepared(_ page:StudioPage,scale:CGFloat = 1) -> CGImage? {
        guard page.valid,page.assets.isSubset(of:Set(assets.keys)),scale.isFinite,scale > 0 else { return nil }
        let size = page.map.size
        let target = CGSize(width:max(1,size.width*scale),height:max(1,size.height*scale))
        guard let c = StudioRaster.context(target) else { return nil }
        c.translateBy(x:0,y:CGFloat(c.height))
        c.scaleBy(x:CGFloat(c.width)/size.width,y:-CGFloat(c.height)/size.height)
        c.interpolationQuality = .high
        draw(page,in:c)
        return c.makeImage()
    }
    func draw(_ page:StudioPage,in c:CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        let map = page.map,frame = page.frame
        let bounds = CGRect(origin:.zero,size:map.size)
        c.clip(to:bounds)
        StudioPaint.background(frame,custom:background,size:map.size,in:c)
        let card = CGRect(x:map.art.minX,y:map.art.minY-map.title,width:map.art.width,height:map.art.height+map.title)
        let radius = frame.kind == .plain ? 0:min(card.width,card.height)*frame.radius
        let shape = Self.round(card,radius)
        if frame.kind != .plain {
            let unit = min(card.width,card.height)
            c.saveGState()
            let factor = sqrt(c.ctm.a*c.ctm.a+c.ctm.b*c.ctm.b)
            if frame.shadow > 0 {
                c.setShadow(offset:.init(width:0,height:-unit*0.020*factor),blur:min(180,unit*0.06*factor),
                            color:CGColor(gray:0,alpha:frame.shadow))
            }
            c.addPath(shape)
            c.setFillColor(StudioRaster.color(frame.dark ? 0x181923:0xf7f7fb))
            c.fillPath()
            c.restoreGState()
        }
        c.saveGState()
        c.addPath(shape)
        c.clip()
        if map.title > 0 {
            let d = min(map.title*0.32,card.width/7)
            for (n,color) in [UInt32(0xff6058),0xffbd44,0x29c63d].enumerated() {
                c.setFillColor(StudioRaster.color(color))
                c.fillEllipse(in:.init(x:card.minX+d*(1.12+CGFloat(n)*1.56),y:card.minY+(map.title-d)/2,width:d,height:d))
            }
        }
        c.clip(to:map.art)
        c.concatenate(map.transform)
        StudioRaster.draw(image,in:image.studioBounds,on:c)
        let layers = page.layers.filter { !$0.hidden }
        let covers = layers.filter { $0.tool == .redact }
        let opaque = covers.filter { $0.style.cover == .solid || $0.style.cover == .sample }
        let spots = layers.filter { $0.tool == .spotlight }
        if let strength = spots.map(\.style.opacity).max() {
            c.saveGState()
            for item in spots {
                c.addRect(page.crop.insetBy(dx:-1,dy:-1))
                c.addPath(Self.round(item.box.intersection(page.crop),item.style.corner))
                c.clip(using:.evenOdd)
            }
            c.setFillColor(CGColor(gray:0,alpha:strength));c.fill(page.crop)
            c.restoreGState()
        }
        // Everything in its order, so that an arrow can point into a covered place. Another
        // mask and a detached magnifier fill all opaque blocks themselves and reveal nothing.
        var below = [StudioLayer]()
        for item in layers {
            if item.tool == .redact { cover(item,in:c,opaque:opaque,below:below,covers:covers,page:page) }
            else { paint(item,in:c,scale:page.scale,covers:covers,crop:page.crop);below.append(item) }
        }
        c.restoreGState()
        if frame.kind != .plain && frame.border > 0 {
            c.addPath(shape)
            c.setStrokeColor(CGColor(gray:1,alpha:0.50))
            c.setLineWidth(frame.border)
            c.strokePath()
        }
    }
    static func round(_ rect:CGRect,_ corner:CGFloat) -> CGPath {
        guard !rect.isEmpty,!rect.isNull else { return CGMutablePath() }
        let r = min(max(0,corner),rect.width/2,rect.height/2)
        return CGPath(roundedRect:rect,cornerWidth:r,cornerHeight:r,transform:nil)
    }
    private func shade(_ layer:StudioLayer) -> UInt32 {
        guard layer.style.cover == .sample else { return layer.style.color }
        let r = layer.box.integral
        let candidates = [CGPoint(x:r.minX-2,y:r.midY),CGPoint(x:r.maxX+2,y:r.midY),
                          CGPoint(x:r.midX,y:r.minY-2),CGPoint(x:r.midX,y:r.maxY+2)]
        return candidates.lazy.compactMap { StudioRaster.sample(image,at:$0) }.first ?? layer.style.color
    }
    private func cover(_ layer:StudioLayer,in c:CGContext,opaque:[StudioLayer],below:[StudioLayer],covers:[StudioLayer],page:StudioPage) {
        let r = layer.box.integral,style = layer.style
        c.saveGState()
        defer { c.restoreGState() }
        c.setShouldAntialias(false)
        c.setFillColor(StudioRaster.color(shade(layer)))
        c.fill(r)
        guard style.cover == .blur || style.cover == .pixels else { return }
        // What people see there: the picture, and above it added pictures and marks.
        let area = r.intersection(page.crop.integral)
        guard !area.isNull,!area.isEmpty,let safe = StudioRaster.context(area.size) else { return }
        safe.translateBy(x:-area.minX,y:area.maxY);safe.scaleBy(x:1,y:-1)
        StudioRaster.draw(image,in:image.studioBounds,on:safe)
        for item in below { paint(item,in:safe,scale:page.scale,covers:covers,crop:page.crop) }
        for item in opaque { safe.setFillColor(StudioRaster.color(shade(item)));safe.fill(item.box.integral) }
        guard let part = safe.makeImage(),let patch = StudioRaster.blur(part,radius:style.strength,pixels:style.cover == .pixels) else { return }
        c.clip(to:area)
        StudioRaster.draw(patch,in:area,on:c)
        for item in opaque { c.setFillColor(StudioRaster.color(shade(item)));c.fill(item.box.integral) }
    }
    private func paint(_ item:StudioLayer,in c:CGContext,scale:CGFloat,covers:[StudioLayer],crop:CGRect) {
        let s = item.style,rect = item.box
        c.saveGState()
        defer { c.restoreGState() }
        if item.angle != 0 && item.tool.rotates {
            c.translateBy(x:rect.midX,y:rect.midY); c.rotate(by:item.angle); c.translateBy(x:-rect.midX,y:-rect.midY)
        }
        // On a mirrored picture letters and added pictures stay readable. The tail of a number points where it was drawn.
        func unmirror() {
            guard item.unmirrorX == true || item.unmirrorY == true else { return }
            c.translateBy(x:rect.midX,y:rect.midY)
            c.scaleBy(x:item.unmirrorX == true ? -1:1,y:item.unmirrorY == true ? -1:1)
            c.translateBy(x:-rect.midX,y:-rect.midY)
        }
        if item.tool != .number { unmirror() }
        c.setAlpha(item.tool == .spotlight ? 1:s.opacity)
        c.setLineWidth(s.width)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setStrokeColor(StudioRaster.color(s.color))
        c.setFillColor(StudioRaster.color(s.color))
        if s.shadow { c.setShadow(offset:.init(width:0,height:-2),blur:max(2,s.width),color:CGColor(gray:0,alpha:0.44)) }
        switch s.line {
        case .solid: break
        case .dash: c.setLineDash(phase:0,lengths:[max(2,s.width*3),max(2,s.width*2)])
        case .dots: c.setLineDash(phase:0,lengths:[0.15,max(2,s.width*2.1)])
        }
        switch item.tool {
        case .pen,.marker: Self.stroke(item,in:c)
        case .arrow,.line,.ruler: Self.linear(item,in:c,scale:scale)
        case .oval,.rectangle,.spotlight:
            if item.tool == .oval { c.addEllipse(in:rect) }
            else { c.addPath(Self.round(rect,s.corner)) }
            if item.tool == .spotlight { if s.width > 0 { c.strokePath() } else { c.beginPath() }; return }
            c.setFillColor(StudioRaster.color(s.fill == .both ? s.fillColor:s.color))
            c.drawPath(using:s.fill == .both ? .fillStroke:s.fill == .fill ? .fill:.stroke)
        case .text:
            if s.textFill {
                c.setFillColor(StudioRaster.color(s.fillColor))
                c.addPath(Self.round(rect,s.corner)); c.fillPath()
            }
            let pad = s.textFill && item.translated != true ? min(8,s.fontSize*0.22):0
            Self.text(item.text,style:s,in:rect.insetBy(dx:pad,dy:pad),on:c,centered:item.translated == true)
        case .number:
            if let tail = item.focus,s.pointer {
                c.move(to:tail)
                c.addLine(to:.init(x:rect.midX-rect.width*0.31,y:rect.midY))
                c.addLine(to:.init(x:rect.midX+rect.width*0.31,y:rect.midY))
                c.closePath();c.fillPath()
            }
            c.fillEllipse(in:rect)
            var style = s
            let digits = style.count.label(item.number)
            let fit = min(rect.width/max(1,CGFloat(digits.count)*0.85),rect.height*0.59)
            style.fontSize = max(4,min(s.fontSize,fit))
            style.alignment = .center; style.color = StudioRaster.ink(on:s.color)
            unmirror()
            Self.text(digits,style:style,in:rect,on:c,centered:true)
        case .lens:
            c.setFillColor(CGColor(gray:0.1,alpha:1)); c.fillEllipse(in:rect)
            c.saveGState()
            c.addEllipse(in:rect); c.clip()
            let p = item.focus ?? item.center
            c.translateBy(x:rect.midX,y:rect.midY)
            c.scaleBy(x:s.zoom,y:s.zoom)
            c.translateBy(x:-p.x,y:-p.y)
            c.setShadow(offset:.zero,blur:0,color:nil)
            c.clip(to:crop)
            StudioRaster.draw(image,in:image.studioBounds,on:c)
            // Never sample raw data under any redaction, regardless of layer order.
            for cover in covers {
                c.setFillColor(StudioRaster.color(cover.style.color))
                c.fill(cover.box.integral)
            }
            c.restoreGState()
            c.strokeEllipse(in:rect)
        case .stamp:
            var style = s
            style.fontSize = min(s.fontSize,min(rect.height,rect.width)*0.83)
            style.alignment = .center
            Self.text(item.text,style:style,in:rect,on:c,centered:true)
        case .image:
            if let id = item.asset, let picture = assets[id] {
                c.addPath(Self.round(rect,s.corner));c.clip()
                StudioRaster.draw(picture,in:rect,on:c)
            }
        case .select,.crop,.redact,.eyedropper: break
        }
    }

    private static func stroke(_ item:StudioLayer,in c:CGContext) {
        let points = item.points,s = item.style
        guard let first = points.first else { return }
        if item.tool == .marker { c.setLineCap(.square) }
        if points.count == 1 { c.fillEllipse(in:.init(x:first.x-s.width/2,y:first.y-s.width/2,width:s.width,height:s.width));return }
        let weighted = item.tool == .pen && s.pressure && item.pressures.count == points.count && item.pressures.contains(where:{ $0 != 1 })
        if weighted {
            c.beginTransparencyLayer(auxiliaryInfo:nil)
            defer { c.endTransparencyLayer() }
            for i in points.indices.dropFirst() {
                c.setLineWidth(s.width*(0.26+0.74*(item.pressures[i-1]+item.pressures[i])*0.5))
                c.move(to:points[i-1]);c.addLine(to:points[i]);c.strokePath()
            }
        } else {
            c.move(to:first)
            if s.smooth && points.count > 2 {
                for i in 1..<(points.count-1) {
                    let a = points[i],b = points[i+1]
                    c.addQuadCurve(to:.init(x:(a.x+b.x)/2,y:(a.y+b.y)/2),control:a)
                }
                c.addLine(to:points[points.count-1])
            } else { c.addLines(between:points) }
            c.strokePath()
        }
    }
    private static func linear(_ item:StudioLayer,in c:CGContext,scale:CGFloat) {
        guard let a = item.points.first,let b = item.points.last else { return }
        let s = item.style,w = max(0.5,s.width),len = hypot(b.x-a.x,b.y-a.y)
        guard len > 0.01 else { return }
        c.translateBy(x:a.x,y:a.y); c.rotate(by:atan2(b.y-a.y,b.x-a.x))
        let head = item.tool == .arrow ? min(len*(s.tip == .both ? 0.42:0.77),max(11,w*4.8)):0
        let far = len-(s.tip == .open ? 0:head*0.65)
        let near = s.tip == .both ? head*0.65:0
        if item.tool == .arrow && s.tip == .broad { c.setLineWidth(w*1.9) }
        c.move(to:.init(x:near,y:0))
        if item.tool == .arrow && s.tip == .sketch {
            c.addCurve(to:.init(x:far,y:0),control1:.init(x:far*0.2,y:-w*2.1),control2:.init(x:far*0.7,y:w*1.8))
        } else { c.addLine(to:.init(x:far,y:0)) }
        c.strokePath()
        c.setLineDash(phase:0,lengths:[])
        if item.tool == .arrow {
            func tip(at x:CGFloat,forward:CGFloat) {
                let wide = head*(s.tip == .broad ? 0.64:0.45)
                c.move(to:.init(x:x-forward*head,y:-wide))
                c.addLine(to:.init(x:x,y:0));c.addLine(to:.init(x:x-forward*head,y:wide))
                if s.tip == .open || s.tip == .sketch { c.strokePath() }
                else {
                    c.addLine(to:.init(x:x-forward*head*0.68,y:0)); c.closePath(); c.fillPath()
                }
            }
            tip(at:len,forward:1)
            if s.tip == .both { tip(at:0,forward:-1) }
            if s.tip == .circle { c.fillEllipse(in:.init(x:-w*1.4,y:-w*1.4,width:w*2.8,height:w*2.8)) }
        } else if item.tool == .ruler {
            for x in [CGFloat.zero,len] { c.move(to:.init(x:x,y:-10));c.addLine(to:.init(x:x,y:10));c.strokePath() }
            let d = Int((s.pointsUnit ? len/scale:len).rounded())
            let text = "\(d) " + (s.pointsUnit ? "pt":"px")
            var style = s
            style.alignment = .center
            style.color = 0xffffff
            let box = CGRect(x:len/2-56,y:-38,width:112,height:31)
            c.setFillColor(StudioRaster.color(0x16161c,0.93))
            c.addPath(round(box,8)); c.fillPath()
            Self.text(text,style:style,in:box,on:c,centered:true)
        }
    }
    static func text(_ text:String,style s:StudioStyle,in box:CGRect,on c:CGContext,centered:Bool = false) {
        guard !text.isEmpty,box.width > 0,box.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        c.saveGState()
        defer { c.restoreGState(); NSGraphicsContext.restoreGraphicsState() }
        c.clip(to:box)
        NSGraphicsContext.current = NSGraphicsContext(cgContext:c,flipped:true)
        let font = s.nsFont
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = s.alignment == .left ? .left:s.alignment == .center ? .center:.right
        paragraph.lineBreakMode = .byWordWrapping
        var attrs:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:NSColor(cgColor:StudioRaster.color(s.color))!,
                                                   .paragraphStyle:paragraph]
        if s.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if s.strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if s.textStroke {
            attrs[.strokeWidth] = -4
            attrs[.strokeColor] = NSColor(cgColor:StudioRaster.color(StudioRaster.ink(on:s.color)))!
        }
        let string = NSAttributedString(string:text,attributes:attrs)
        let opts:NSString.DrawingOptions = [.usesLineFragmentOrigin,.usesFontLeading]
        var rect = box
        if centered {
            let height = string.boundingRect(with:box.size,options:opts).height
            rect.origin.y += (box.height-height)/2
        }
        string.draw(with:rect,options:opts)
    }
}

extension StudioStyle {
    var nsFont:NSFont {
        let plain = NSFont(name:font,size:fontSize) ?? NSFont.systemFont(ofSize:fontSize,weight:bold ? .bold:.regular)
        var traits = plain.fontDescriptor.symbolicTraits
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        return NSFont(descriptor:plain.fontDescriptor.withSymbolicTraits(traits),size:fontSize) ?? plain
    }
}
extension StudioLayer {
    /// What the words need in a box of this width.
    var textHeight:CGFloat {
        let pad:CGFloat = style.textFill ? 16:0
        let rect = (text as NSString).boundingRect(with:.init(width:max(1,box.width-pad),height:50000),
                                                   options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:style.nsFont])
        return ceil(rect.height)+pad+4
    }
}
