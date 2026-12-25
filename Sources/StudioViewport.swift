import CoreGraphics
import Foundation

struct StudioViewport {
    let bounds:CGRect
    let image:CGRect
    let scale:CGFloat
    let fit:CGFloat
    let map:StudioMap

    init(bounds:CGRect,page:StudioPage,zoom:CGFloat? = nil,pan:CGPoint = .zero) {
        self.bounds = bounds
        map = page.map
        fit = max(0.001,min((bounds.width-40)/map.size.width,(bounds.height-40)/map.size.height,2))
        scale = min(40,max(min(0.01,fit),zoom ?? fit))
        let w = map.size.width*scale,h = map.size.height*scale
        let maxX = max(0,(w-bounds.width)/2+40),maxY = max(0,(h-bounds.height)/2+40)
        let dx = min(maxX,max(-maxX,pan.x)),dy = min(maxY,max(-maxY,pan.y))
        image = CGRect(x:bounds.midX-w/2+dx,y:bounds.midY-h/2+dy,width:w,height:h)
    }
    var offset:CGPoint { CGPoint(x:image.midX-bounds.midX,y:image.midY-bounds.midY) }
    func zoom(to value:CGFloat,at point:CGPoint) -> (CGFloat,CGPoint) {
        let next = min(40,max(min(0.01,fit),value))
        let delta = offset,k = next/scale
        return (next,.init(x:delta.x+(image.midX-point.x)*(k-1),y:delta.y+(image.midY-point.y)*(k-1)))
    }
    func point(_ src:CGPoint) -> CGPoint {
        let v = map.output(src)
        return CGPoint(x:image.minX+v.x*scale,y:image.minY+v.y*scale)
    }
    func source(_ pt:CGPoint) -> CGPoint {
        map.source(.init(x:(pt.x-image.minX)/scale,y:(pt.y-image.minY)/scale))
    }
    func frame(_ rect:CGRect) -> CGRect {
        let position = rect.applying(map.transform)
        return .init(x:image.minX+position.minX*scale,y:image.minY+position.minY*scale,
                     width:position.width*scale,height:position.height*scale)
    }
}

struct StudioMarkerLine:Equatable {
    var box:CGRect
    var words:[CGRect]
    func segment(from start:CGPoint,to end:CGPoint) -> CGRect? {
        let a = start.y <= end.y ? start:end,b = start.y <= end.y ? end:start
        guard box.minY <= b.y,box.maxY >= a.y else { return nil }
        let both = a.y >= box.minY && b.y <= box.maxY
        let left = both ? min(a.x,b.x):a.y >= box.minY ? a.x:box.minX
        let right = both ? max(a.x,b.x):b.y <= box.maxY ? b.x:box.maxX
        let found = words.filter { $0.maxX >= left && $0.minX <= right }
        if !found.isEmpty { return found.reduce(CGRect.null) { $0.union($1) } }
        guard words.isEmpty else { return nil }
        let x = max(left,box.minX)
        guard min(right,box.maxX)-x >= 1 else { return nil }
        return .init(x:x,y:box.minY,width:min(right,box.maxX)-x,height:box.height)
    }
    static func strokes(_ lines:[StudioMarkerLine],from:CGPoint,to:CGPoint,style:StudioStyle) -> [StudioLayer] {
        let start = lines.first { $0.box.contains(from) }
        guard let start else { return [] }
        return lines.compactMap { line in
            guard let box = line.segment(from:CGPoint(x:from.x,y:start.box.midY),to:to) else { return nil }
            var layer = StudioLayer(.marker,box,style:style)
            let inset = min(box.width*0.49,box.height*0.4)
            layer.style.width = min(256,max(1,box.height*1.05))
            layer.points = [.init(x:box.minX+inset,y:box.midY),.init(x:box.maxX-inset,y:box.midY)]
            layer.style.pressure = false
            layer.updateBounds()
            return layer
        }
    }
}

/// Find the contiguous run of pixels with a similar color by taking a
/// single row/column. This avoids decoding a full image on every mouse move.
enum StudioRuler {
    static func range(_ image:CGImage,through p:CGPoint,vertical:Bool,threshold:Int = 18) -> (CGPoint,CGPoint)? {
        let size = CGSize(width:image.width,height:image.height)
        guard CGRect(origin:.zero,size:size).contains(p) else { return nil }
        let x = Int(p.x),y = Int(p.y)
        let row = vertical ? CGRect(x:x,y:0,width:1,height:image.height):CGRect(x:0,y:y,width:image.width,height:1)
        guard let source = image.cropping(to:row),
              let c = CGContext(data:nil,width:source.width,height:source.height,bitsPerComponent:8,bytesPerRow:source.width*4,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = c.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        c.draw(source,in:CGRect(origin:.zero,size:row.size))
        let pivot = vertical ? y:x
        let limit = vertical ? image.height:image.width
        func near(_ i:Int) -> Bool {
            for j in 0..<4 where abs(Int(bytes[pivot*4+j])-Int(bytes[i*4+j])) > threshold { return false }
            return true
        }
        var left = pivot,right = pivot+1
        while left > 0 && near(left-1) { left -= 1 }
        while right < limit && near(right) { right += 1 }
        if vertical { return (.init(x:p.x,y:CGFloat(left)),.init(x:p.x,y:CGFloat(right))) }
        return (.init(x:CGFloat(left),y:p.y),.init(x:CGFloat(right),y:p.y))
    }
}
