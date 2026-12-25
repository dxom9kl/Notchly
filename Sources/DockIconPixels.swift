import AppKit

/// Small cached derivatives of the icon NSWorkspace actually supplied. Use
/// image identity so replacing a custom icon invalidates the derived image.
@MainActor
final class DockIconPixels {
    static let shared = DockIconPixels()
    private final class Pair {
        weak var source:NSImage?
        var outline:NSImage?
        var pixel:NSImage?
        var last:UInt64 = 0
    }
    // Keep the small active set predictable even when NSCache would
    // immediately evict and rebuild every visible icon under memory
    // pressure. 80 complete pairs cost under 3 MiB in pixel buffers.
    private var cache:[ObjectIdentifier:Pair] = [:]
    private var generation:UInt64 = 0
    private let capacity:Int
    var count:Int { cache.count }

    init(capacity:Int = 80) { self.capacity = min(80,max(1,capacity)) }

    func image(_ source:NSImage, pixel:Bool) -> NSImage {
        let key = ObjectIdentifier(source)
        generation &+= 1
        let pair:Pair
        if let existing = cache[key],existing.source === source { pair = existing }
        else {
            if cache.count >= capacity {
                cache = cache.filter { $0.value.source != nil }
                if cache.count >= capacity,let oldest = cache.min(by:{ $0.value.last < $1.value.last })?.key {
                    cache.removeValue(forKey:oldest)
                }
            }
            pair = Pair()
            pair.source = source
            cache[key] = pair
        }
        pair.last = generation
        if let ready = pixel ? pair.pixel:pair.outline { return ready }
        guard let made = make(source,pixel:pixel) else { return source }
        if pixel { pair.pixel = made } else { pair.outline = made }
        return made
    }

    private func make(_ source:NSImage,pixel:Bool) -> NSImage? {
        let n = pixel ? 20:92
        let box = CGRect(x:0,y:0,width:n,height:n)
        var proposed = CGRect(x:0,y:0,width:96,height:96)
        guard let img = source.cgImage(forProposedRect:&proposed,context:nil,hints:nil),
              let space = CGColorSpace(name:CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,
                                  space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let ptr = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        ctx.interpolationQuality = .high
        let scale = CGFloat(n)/CGFloat(max(img.width,img.height))
        let w = CGFloat(img.width)*scale,h = CGFloat(img.height)*scale
        ctx.clear(box)
        ctx.draw(img,in:CGRect(x:(box.width-w)/2,y:(box.height-h)/2,width:w,height:h))
        let count = n*n
        if pixel {
            for i in stride(from:0,to:4*count,by:4) {
                let a = Int(ptr[i+3])
                if a < 94 {
                    for j in 0...3 { ptr[i+j] = 0 }
                } else {
                    // Quantize the palette as well as the grid. Sampling
                    // with interpolation disabled preserves the steps.
                    for k in 0..<3 {
                        let value = Int(ptr[i+k])*255/a
                        ptr[i+k] = UInt8(clamping:((value+12)/25)*25)
                    }
                    ptr[i+3] = 255
                }
            }
        } else {
            var levels = [Int](repeating:0,count:count)
            var alpha = levels
            for i in levels.indices {
                alpha[i] = Int(ptr[4*i+3])
                levels[i] = (Int(ptr[4*i])*54+Int(ptr[4*i+1])*183+Int(ptr[4*i+2])*19)/256
            }
            func contrast(_ i:Int,_ j:Int) -> Int {
                max(abs(levels[j]-levels[i]),abs(alpha[j]-alpha[i]))
            }
            for i in levels.indices {
                let y = i/n,x = i%n
                var a = alpha[i]/14
                if min(x,y,n-1-x,n-1-y) >= 2 {
                    let axis = max(contrast(i-2,i+2),contrast(i-2*n,i+2*n))
                    let diagonal = max(contrast(i-n-1,i+n+1),contrast(i-n+1,i+n-1))
                    a = max(a,(max(axis,diagonal)-11)*3)
                }
                let byte = UInt8(clamping:a)
                for k in 0...3 { ptr[i*4+k] = byte }
            }
        }
        guard let rendered = ctx.makeImage() else { return nil }
        let image = NSImage(cgImage:rendered,size:box.size)
        image.isTemplate = !pixel
        return image
    }
}
