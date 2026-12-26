import AppKit
import SwiftUI

struct StudioBoard: NSViewRepresentable {
    @ObservedObject var document:StudioDocument
    var floating = false
    func makeNSView(context:Context) -> StudioBoardView { StudioBoardView(document,floating:floating) }
    func updateNSView(_ view:StudioBoardView,context:Context) { view.refresh() }
    static func dismantleNSView(_ view:StudioBoardView,coordinator:()) { view.discard() }
}

@MainActor
final class StudioBoardView:NSView {
    let doc:StudioDocument
    let floating:Bool
    var working:StudioPage?
    var gesture:StudioGesture?
    var range:StudioLayer?
    var measureKey:Int?
    var pointer:CGPoint?
    var space = false
    var moving:(CGPoint,CGPoint)?
    var input:StudioTextView?
    var writing:StudioLayer?
    var insertText = false
    private var tracking:NSTrackingArea?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder:Bool { true }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    var viewport:StudioViewport {
        StudioViewport(bounds:bounds,page:doc.page,zoom:doc.fit ? nil:doc.zoom,pan:doc.pan)
    }
    init(_ document:StudioDocument,floating:Bool = false) {
        doc = document
        self.floating = floating
        super.init(frame:.zero)
        document.zoomBy = { [weak self] factor in
            guard let self else { return }
            self.zoom(self.viewport.scale*factor,at:.init(x:self.bounds.midX,y:self.bounds.midY))
        }
        document.onFocus = { [weak self] in self?.focus() }
        document.onText = { [weak self] id in
            guard let self,let layer = self.doc.page.layers.first(where:{ $0.id == id }) else { return }
            self.write(layer,new:false)
        }
        document.finishText = { [weak self] in self?.finish(true) }
        registerForDraggedTypes([.fileURL,.png,.tiff])
        setContentHuggingPriority(.init(rawValue:1),for:.horizontal)
        setContentHuggingPriority(.init(rawValue:1),for:.vertical)
    }
    required init?(coder:NSCoder) { nil }
    func discard() {
        unregisterDraggedTypes()
        doc.zoomBy = nil;doc.onFocus = {};doc.onText = { _ in };doc.finishText = {}
        gesture = nil;working = nil
        finish(false)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.focus() } }
    }
    func focus() { if window?.firstResponder !== self { window?.makeFirstResponder(self) } }
    func refresh() {
        if let input,let writing { align(input,writing) }
        window?.invalidateCursorRects(for:self)
        needsDisplay = true
    }
    override func setFrameSize(_ newSize:NSSize) {
        super.setFrameSize(newSize)
        if let input,let writing { align(input,writing) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],
                                  owner:self,userInfo:nil)
        tracking = area;addTrackingArea(area)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor:NSCursor = space ? .openHand:doc.tool == .select ? .arrow:doc.tool == .text ? .iBeam:.crosshair
        addCursorRect(bounds,cursor:cursor)
    }

    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let area = viewport
        var page = working ?? doc.page
        if let writing { page.layers.removeAll { $0.id == writing.id } }
        if let range { page.layers.append(range) }
        c.saveGState()
        c.clip(to:bounds)
        // A non-opaque view inherits the pixels under its margins. Clearing
        // the context here would punch a hole in the enclosing surface.
        if !floating {
            c.setFillColor(StudioRaster.color(doc.skin.canvas));c.fill(bounds)
        }
        let box = area.image
        c.saveGState()
        if doc.expandCapture == nil {
            c.setShadow(offset:.init(width:0,height:-3),blur:11,color:CGColor(gray:0,alpha:0.36))
        }
        c.setFillColor(CGColor(gray:0.16,alpha:1));c.fill(box)
        c.restoreGState()
        if page.frame.transparent || page.correction.cutout || !doc.canvas.image.studioBounds.contains(page.crop) {
            let clip = box.intersection(bounds)
            if !clip.isNull {
                c.setFillColor(CGColor(gray:0.2,alpha:1))
                let grid:CGFloat = 11
                for y in 0..<Int(ceil(clip.height/grid)) {
                    for x in stride(from:y%2,to:Int(ceil(clip.width/grid)),by:2) {
                        c.fill(CGRect(x:clip.minX+CGFloat(x)*grid,y:clip.minY+CGFloat(y)*grid,width:grid,height:grid).intersection(clip))
                    }
                }
            }
        }
        c.saveGState()
        c.translateBy(x:box.minX,y:box.minY)
        c.scaleBy(x:area.scale,y:area.scale)
        c.interpolationQuality = area.scale >= 5 ? .none:.high
        doc.prepared.draw(page,in:c)
        c.restoreGState()
        let blue = StudioRaster.color(doc.skin.accent)
        if doc.expandCapture != nil {
            c.setStrokeColor(blue)
            c.stroke(box.insetBy(dx:-0.5,dy:-0.5),width:1)
        }
        let chosen = gesture?.selection ?? doc.selection
        if writing == nil && (gesture?.mode != .create || doc.tool == .select) {
            for layer in page.layers where chosen.contains(layer.id) && !layer.hidden {
                selection(layer,in:c,area:area,controls:chosen.count == 1 && !layer.locked)
            }
        }
        if let rect = gesture?.rect,!rect.isNull {
            let b = area.frame(rect)
            if gesture?.mode == .crop {
                c.saveGState();c.clip(to:box)
                c.setFillColor(CGColor(gray:0,alpha:0.57))
                c.addRect(box);c.addRect(b);c.fillPath(using:.evenOdd)
                c.restoreGState()
                c.setStrokeColor(CGColor(gray:1,alpha:0.55));c.setLineWidth(0.8)
                for n:CGFloat in [1,2] {
                    let x = b.minX+b.width*n/3,y = b.minY+b.height*n/3
                    c.move(to:.init(x:x,y:b.minY));c.addLine(to:.init(x:x,y:b.maxY))
                    c.move(to:.init(x:b.minX,y:y));c.addLine(to:.init(x:b.maxX,y:y))
                }
                c.strokePath()
                label("\(Int(rect.width)) × \(Int(rect.height))",at:CGPoint(x:b.midX,y:b.minY-14),in:c)
            } else {
                c.setFillColor(blue.copy(alpha:0.12)!);c.fill(b)
            }
            c.setStrokeColor(blue);c.setLineWidth(1.3);c.stroke(b)
        }
        if let guide = gesture?.guide {
            c.setLineWidth(1);c.setLineDash(phase:0,lengths:[4,4])
            c.setStrokeColor(StudioRaster.color(0xff65b0))
            if let x = guide.vertical {
                c.move(to:area.point(.init(x:x,y:page.crop.minY)));c.addLine(to:area.point(.init(x:x,y:page.crop.maxY)))
            }
            if let y = guide.horizontal {
                c.move(to:area.point(.init(x:page.crop.minX,y:y)));c.addLine(to:area.point(.init(x:page.crop.maxX,y:y)))
            }
            c.strokePath();c.setLineDash(phase:0,lengths:[])
        }
        if let pointer,doc.tool == .eyedropper,let rgb = StudioRaster.sample(doc.prepared.image,at:area.source(pointer)) {
            label(String(format:"#%06X",rgb),at:.init(x:pointer.x,y:pointer.y-31),in:c)
            c.setFillColor(StudioRaster.color(rgb));c.setStrokeColor(CGColor(gray:1,alpha:1))
            let spot = CGRect(x:pointer.x+12,y:pointer.y-7,width:16,height:16)
            c.fillEllipse(in:spot);c.strokeEllipse(in:spot)
        }
        c.restoreGState()
    }

    private func selection(_ layer:StudioLayer,in c:CGContext,area:StudioViewport,controls:Bool) {
        let points = StudioHandle.positions(layer,zoom:area.scale)
        let blue = StudioRaster.color(doc.skin.accent)
        c.saveGState()
        defer { c.restoreGState() }
        c.setLineWidth(1);c.setStrokeColor(blue)
        if !layer.tool.linear {
            c.addLines(between:points.prefix(4).map { area.point($0.1) });c.closePath();c.strokePath()
        }
        if !controls { return }
        for (kind,location) in points {
            let pt = area.point(location)
            if kind == .spin {
                let anchor = CGPoint(x:layer.box.midX,y:layer.box.minY).studioRotated(around:layer.center,radians:layer.angle)
                c.move(to:pt);c.addLine(to:area.point(anchor));c.strokePath()
            }
            if kind == .focus {
                c.setLineDash(phase:0,lengths:[3,3]);c.move(to:pt);c.addLine(to:area.point(layer.center))
                c.strokePath();c.setLineDash(phase:0,lengths:[])
            }
            let d:CGFloat = kind == .focus || kind == .spin ? 10:7
            let rect = CGRect(x:pt.x-d/2,y:pt.y-d/2,width:d,height:d)
            c.setFillColor(kind == .focus ? StudioRaster.color(0xffb240):blue)
            c.fillEllipse(in:rect);c.setStrokeColor(CGColor(gray:1,alpha:0.94));c.strokeEllipse(in:rect)
            c.setStrokeColor(blue)
        }
    }
    private func label(_ text:String,at point:CGPoint,in c:CGContext) {
        let attrs:[NSAttributedString.Key:Any] = [.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.medium),.foregroundColor:NSColor.white]
        let value = NSAttributedString(string:text,attributes:attrs)
        let size = value.size(),width = size.width+14
        let x = max(2,min(bounds.width-width-2,point.x-width/2)),y = max(2,min(bounds.height-24,point.y-11))
        c.addPath(CGPath(roundedRect:.init(x:x,y:y,width:width,height:22),cornerWidth:5,cornerHeight:5,transform:nil))
        c.setFillColor(CGColor(gray:0,alpha:0.82));c.fillPath()
        value.draw(at:.init(x:x+7,y:y+(22-size.height)/2))
    }
}
