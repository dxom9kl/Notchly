import Foundation
import CoreGraphics

/// A short signature for each row. Preserve the source's vertical resolution
/// so that even a single pixel of motion has an exact integer displacement.
struct StudioScrollSample {
    let columns:Int
    let height:Int
    let values:[UInt8]
    init?(_ image:CGImage) {
        let columns = min(96,image.width),height = image.height
        guard columns >= 12,height >= 40,height <= 16384 else { return nil }
        var values = [UInt8](repeating:0,count:columns*height)
        let ok = values.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data:raw.baseAddress,width:columns,height:height,bitsPerComponent:8,bytesPerRow:columns,
                                    space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { return false }
            c.interpolationQuality = .low
            c.draw(image,in:CGRect(x:0,y:0,width:columns,height:height));return true
        }
        guard ok else { return nil }
        self.columns = columns;self.height = height
        self.values = values
    }
    struct Shift:Equatable {
        let delta:Int
        let top:Int
        let bottom:Int
        let edges:Range<Int>
    }
    enum Motion:Equatable {
        case still,ambiguous,shift(Shift)
    }

    func match(_ next:Self) -> Motion {
        let w = columns,h = height
        guard w == next.columns,h == next.height else { return .ambiguous }
        var changes = [Int](repeating:0,count:w)
        var rows = [Int](repeating:0,count:h)
        for i in 0..<values.count where abs(Int(values[i])-Int(next.values[i])) > 8 {
            changes[i%w] += 1
            rows[i/w] += 1
        }
        let total = changes.reduce(0,+)
        guard total >= max(8,w*h/1500) else { return .still }
        let floor = max(2,(changes.max() ?? 1)/24)
        let active = changes.indices.filter { changes[$0] >= floor }
        guard active.count >= max(3,w/11),let from = active.first,let to = active.last else { return .still }
        // The end of one long line changes only a few rows and is no fixed sidebar.
        // At the very edge the scroll bar moves, which says nothing.
        let left = min(from,changes.firstIndex(where:{ $0 > 0 }) ?? from)
        let right = max(to,changes.dropLast(max(1,w/48)).lastIndex(where:{ $0 > 0 }) ?? to)
        let minChanged = max(1,active.count/32)
        guard let first = rows.firstIndex(where:{ $0 >= minChanged }),
              let last = rows.lastIndex(where:{ $0 >= minChanged }),last-first > h/6 else { return .still }
        let top = first,bottom = h-last-1
        let maxStep = min(last-first-max(12,h/14),h*87/100)
        guard maxStep > 0 else { return .ambiguous }
        // Independent bands vote for row offsets. A changing advert or clock
        // cannot veto matches in the rest of the document. Repetitive runs
        // and the blank areas between paragraphs do not cast a vote.
        let bands = min(5,max(1,active.count/10))
        var votes = [Int](repeating:0,count:2*maxStep+1)
        for part in 0..<bands {
            let block = Array(active[(part*active.count/bands)..<((part+1)*active.count/bands)])
            var index = [UInt64:[Int]]()
            func signature(_ data:[UInt8],_ row:Int,_ bias:Int) -> UInt64? {
                var key:UInt64 = 1469598103934665603
                var signal = 0
                for x in block {
                    let val = Int(data[row*w+x]),before = Int(data[(row-1)*w+x])
                    key = (key ^ UInt64((val+bias)>>4)) &* 1099511628211
                    signal += abs(before-val)
                }
                guard signal > max(6,block.count/2) else { return nil }
                return key
            }
            for bias in [0,8] {
                index.removeAll(keepingCapacity:true)
                for y in max(top,1)...last {
                    guard let key = signature(values,y,bias) else { continue }
                    if (index[key]?.count ?? 0) < 15 { index[key,default:[]].append(y) }
                }
                for y in max(top,1)...last {
                    guard let key = signature(next.values,y,bias),let hits = index[key],hits.count < 15 else { continue }
                    for old in hits {
                        let d = old-y
                        if d != 0,abs(d) <= maxStep { votes[d+maxStep] += max(1,12/hits.count) }
                    }
                }
            }
        }
        let best = votes.indices.filter { votes[$0] >= 8 }.sorted { votes[$0] > votes[$1] }.prefix(10)
        var matches = [(step:Int,quality:Double,count:Int)]()
        for address in best {
            let delta = address-maxStep,d = abs(delta),end = h-bottom-d
            guard end > top else { continue }
            let a = delta > 0 ? values:next.values,b = delta > 0 ? next.values:values
            var positive = 0,relevant = 0,confirmed = 0
            for y in top..<end {
                var correct = 0,distinct = 0
                let i = y*w,j = (y+d)*w
                for x in active {
                    let change = abs(Int(a[i+x])-Int(b[i+x]))
                    if change < 8 { continue }
                    let cost = abs(Int(a[j+x])-Int(b[i+x]))
                    if cost <= 7 || cost*3 < change { correct += 1 }
                    distinct += 1
                }
                if distinct != 0 && correct*3 >= distinct*2 { confirmed += 1 }
                positive += correct
                relevant += distinct
            }
            guard relevant >= max(9,active.count/2),confirmed >= 3 else { continue }
            let rate = Double(positive)/Double(relevant)
            if rate >= 0.67 {
                let rank = rate*0.76+min(1,Double(confirmed)/Double(max(4,(end-top)/4)))*0.12 +
                    min(1,Double(votes[address])/Double(max(1,votes[best.first ?? address])))*0.12
                matches.append((delta,rank,votes[address]))
            }
        }
        let ordered = matches.sorted { $0.quality > $1.quality }
        guard let match = ordered.first else { return .ambiguous }
        if ordered.count > 1,match.quality-ordered[1].quality < 0.025,abs(match.step-ordered[1].step) > 1,
           ordered[1].count*4 >= match.count*3 { return .ambiguous }
        return .shift(.init(delta:match.step,top:top,bottom:bottom,edges:left..<(right+1)))
    }
}

/// Commit only the leading part of each frame. Keep one undecided tail.
/// Each source row is copied at most once, without retaining previous full
/// screenshots or redrawing the whole page on every scroll event.
final class StudioScrollBook {
    enum Result:Equatable { case still,miss,backward,added(Int),full }
    private let w:Int,h:Int,limit:Int
    private var sample:StudioScrollSample
    private var tail:CGImage
    private var start = 0
    private var pieces = [CGImage]()
    // Committed rows never change. Keep one oversampled preview per strip.
    private var miniatures = [Int:CGImage]()
    private var miniatureBytes = 0
    private var committed = 0
    private var knownLeft:Int,knownRight:Int
    private var pinnedSides:(CGImage,Int,Int)?
    private(set) var height:Int
    var width:Int { w }
    var full:Bool { height >= limit }
    private static let rgb = CGColorSpace(name:CGColorSpace.sRGB)!

    init?(_ image:CGImage,maximum:Int = 30000) {
        let w = image.width,h = image.height
        guard w >= 12,w <= 16384,h >= 40,w*h <= 80_000_000,let sample = StudioScrollSample(image) else { return nil }
        self.w = w;self.h = h;self.height = h;tail = image;self.sample = sample
        limit = max(h,min(maximum > 0 ? maximum:65535,65535,80_000_000/w))
        knownLeft = w;knownRight = 0
    }

    func append(_ image:CGImage) -> Result {
        if full { return .full }
        guard image.width == w,image.height == h,let next = StudioScrollSample(image) else { return .miss }
        let shift:StudioScrollSample.Shift
        switch sample.match(next) {
        case .still:return .still
        case .ambiguous:return .miss
        case .shift(let s):shift = s
        }
        let d = shift.delta
        if d < 0 { return .backward }
        let end = h-shift.bottom,begin = shift.top+d
        // If the fixed footer has grown, don't risk losing a block of text.
        guard begin < end,start <= end else { return .miss }
        let split = max(start,begin+(end-begin)*2/3)
        if split > start {
            guard let cut = tail.cropping(to:CGRect(x:0,y:start,width:w,height:split-start)),
                  let ctx = Self.context(w,split-start) else { return .miss }
            ctx.draw(cut,in:CGRect(x:0,y:0,width:w,height:split-start))
            guard let copy = ctx.makeImage() else { return .miss }
            pieces.append(copy)
            committed += split-start
        }
        let margin = (w+sample.columns-1)/sample.columns
        knownLeft = min(knownLeft,max(0,shift.edges.lowerBound*w/sample.columns-margin))
        knownRight = max(knownRight,min(w,shift.edges.upperBound*w/sample.columns+margin))
        if pinnedSides == nil && (knownLeft > w/12 || knownRight < w-w/12) {
            pinnedSides = (tail,shift.top,shift.bottom)
        }
        start = split-d
        tail = image;sample = next
        height = min(limit,height+d)
        return full ? .full:.added(d)
    }

    private static func context(_ width:Int,_ height:Int) -> CGContext? {
        CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                  space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func miniature(_ piece: CGImage, index: Int, scale: CGFloat) -> CGImage {
        guard scale <= 0.25 else { return piece }
        let width = max(1, Int(ceil(CGFloat(w) * scale * 2)))
        let rows = max(1, Int(ceil(CGFloat(piece.height) * scale * 2)))
        if let cached = miniatures[index], cached.width >= width && cached.height >= rows { return cached }
        let bytes = width * rows * 4
        guard miniatureBytes + bytes <= 6 << 20, let ctx = Self.context(width,rows) else { return piece }
        ctx.interpolationQuality = .high
        ctx.draw(piece,in:CGRect(x:0,y:0,width:width,height:rows))
        guard let reduced = ctx.makeImage() else { return piece }
        if let old = miniatures.updateValue(reduced, forKey:index) { miniatureBytes -= old.bytesPerRow * old.height }
        miniatureBytes += bytes
        return reduced
    }

    func image(maxSide:Int? = nil) -> CGImage? {
        let scale = maxSide.map { min(1,CGFloat(max(1,$0))/CGFloat(max(w,height))) } ?? 1
        let px = max(1,Int((CGFloat(w)*scale).rounded())),py = max(1,Int((CGFloat(height)*scale).rounded()))
        guard let ctx = Self.context(px,py) else { return nil }
        ctx.scaleBy(x:CGFloat(px)/CGFloat(w),y:CGFloat(py)/CGFloat(height))
        ctx.interpolationQuality = scale < 1 ? .medium:.none
        var y = height
        for (index,piece) in pieces.enumerated() where y > 0 {
            y -= piece.height
            let source = maxSide == nil ? piece : miniature(piece,index:index,scale:scale)
            ctx.draw(source,in:CGRect(x:0,y:y,width:w,height:piece.height))
        }
        let extra = max(0,h-start-y)
        if y > 0,let part = tail.cropping(to:CGRect(x:0,y:start,width:w,height:h-start-extra)) {
            ctx.draw(part,in:CGRect(x:0,y:0,width:w,height:y))
        }
        // Render stationary sidebars just once, extending their background
        // over the new space. Moving content is never painted over by a mask.
        if let (original,top,bottom) = pinnedSides,height > h,top+bottom < h {
            let sides = [0..<knownLeft,knownRight..<w]
            for span in sides where span.count > w/12 {
                guard let first = original.cropping(to:CGRect(x:span.lowerBound,y:0,width:span.count,height:h-bottom)),
                      let strip = original.cropping(to:CGRect(x:span.lowerBound,y:h-bottom-1,width:span.count,height:1)) else { continue }
                ctx.draw(first,in:CGRect(x:span.lowerBound,y:height-h+bottom,width:span.count,height:h-bottom))
                ctx.draw(strip,in:CGRect(x:span.lowerBound,y:bottom,width:span.count,height:height-h))
            }
        }
        return ctx.makeImage()
    }
}
