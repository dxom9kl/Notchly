import AppKit
import SwiftUI

/// Move and resize normalized annotations without rounding them to the size
/// of the preview. Negative space around a zoomed source stays addressable.
struct FilmHandle {
    let column:Int
    let row:Int
    static let move = FilmHandle(column:0,row:0)
    static let edges = [(-1,-1),(0,-1),(1,-1),(-1,0),(1,0),(-1,1),(0,1),(1,1)].map { FilmHandle(column:$0.0,row:$0.1) }
    func center(_ rect:CGRect) -> CGPoint {
        CGPoint(x:rect.midX+CGFloat(column)*rect.width/2,y:rect.midY+CGFloat(row)*rect.height/2)
    }
    func change(_ box:CGRect,translation:CGSize,surface:CGSize) -> CGRect {
        guard surface.width > 0,surface.height>0 else { return box }
        let dx = translation.width/surface.width,dy = translation.height/surface.height
        if column == 0 && row == 0 { return box.offsetBy(dx:dx,dy:dy).constrained() }
        let w = min(max(0.008,6/surface.width),box.width),h = min(max(0.008,6/surface.height),box.height)
        let a = column < 0 ? max(0,min(box.maxX-w,box.minX+dx)):box.minX
        let b = column > 0 ? min(1,max(a+w,box.maxX+dx)):box.maxX
        let c = row < 0 ? max(0,min(box.maxY-h,box.minY+dy)):box.minY
        let d = row > 0 ? min(1,max(c+h,box.maxY+dy)):box.maxY
        return CGRect(x:a,y:c,width:b-a,height:d-c).constrained()
    }
}

private struct FilmHandles:View {
    let area:CGRect
    let surface:CGRect
    let tint:Color
    var shade = false
    var scalable = true
    var change:(CGRect)->Void
    @State private var before:CGRect?
    var body:some View {
        let box = area.using(surface.size).offsetBy(dx:surface.minX,dy:surface.minY)
        ZStack(alignment:.topLeading) {
            if shade {
                Path { path in path.addRect(surface);path.addRect(box) }
                    .fill(.black.opacity(0.63),style:FillStyle(eoFill:true)).allowsHitTesting(false)
            }
            Rectangle().fill(.clear).contentShape(Rectangle())
                .overlay(Rectangle().strokeBorder(tint,lineWidth:1.6).shadow(radius:1))
                .frame(width:box.width,height:box.height)
                .gesture(gesture(.move))
                .position(x:box.midX,y:box.midY)
            if scalable {
                ForEach(FilmHandle.edges.indices,id:\.self) { index in
                    let knob = FilmHandle.edges[index]
                    if box.width>40 || knob.column != 0 {
                        if box.height>40 || knob.row != 0 {
                            Circle().fill(.white).overlay(Circle().strokeBorder(tint,lineWidth:1.2))
                                .shadow(color:.black.opacity(0.3),radius:1).frame(width:9,height:9)
                                .frame(width:18,height:18).contentShape(Rectangle())
                                .gesture(gesture(knob)).position(knob.center(box))
                        }
                    }
                }
            }
        }
    }
    private func gesture(_ handle:FilmHandle) -> some Gesture {
        DragGesture(minimumDistance:0,coordinateSpace:.named("film.scene")).onChanged { event in
            if before == nil { before = area }
            let next = handle.change(before ?? area,translation:event.translation,surface:surface.size)
            change(next)
        }.onEnded { _ in before = nil }
    }
}

struct FilmStage:View {
    @ObservedObject var doc:FilmDocument
    @ObservedObject var transport:FilmTransport
    @State private var pressed:CGRect?
    var body:some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color.black
                if let frame = transport.frame {
                    let fit = frame.image.studioSize
                    // The handles for cropping lie on the edge and need some room around the picture.
                    let room:CGFloat = doc.cropping ? 12:0
                    let ratio = min((size.width-2*room)/fit.width,(size.height-2*room)/fit.height)
                    let w = max(0,fit.width*ratio),h = max(0,fit.height*ratio)
                    let origin = CGPoint(x:(size.width-w)/2,y:(size.height-h)/2)
                    Image(decorative:frame.image,scale:1).resizable().interpolation(.high)
                        .frame(width:w,height:h).contentShape(Rectangle())
                        .onTapGesture(count:2) { if !doc.cropping && !doc.busy { transport.toggle() } }
                    if !transport.playing && !doc.busy && ratio>0 {
                        overlay(frame,origin:origin,fit:ratio)
                    }
                } else { ProgressView().controlSize(.small) }
                if transport.loading && transport.frame != nil {
                    ProgressView().controlSize(.small)
                        .padding(10).background(.black.opacity(0.55),in:Circle())
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing)
                        .padding(12).allowsHitTesting(false)
                }
                if let message = doc.message {
                    VStack {
                        Spacer()
                        Button { doc.message = nil } label:{
                            HStack(spacing:8) {
                                Image(systemName:doc.messageError ? "exclamationmark.triangle.fill":"checkmark.circle.fill")
                                    .foregroundStyle(doc.messageError ? .yellow:.mint)
                                Text(message).lineLimit(3).multilineTextAlignment(.leading)
                                if doc.messageError { Image(systemName:"xmark").font(.caption) }
                            }.font(.system(size:12,weight:.medium)).padding(.horizontal,15).padding(.vertical,9)
                                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
                        }.buttonStyle(.plain).shadow(radius:4)
                    }.padding(16)
                }
                if let processing = doc.processing { task(processing) }
            }
            .coordinateSpace(name:"film.scene")
            .clipped()
        }
    }

    @ViewBuilder private func overlay(_ frame:FilmPreview,origin:CGPoint,fit:CGFloat) -> some View {
        let display = CGAffineTransform(a:fit,b:0,c:0,d:fit,tx:origin.x,ty:origin.y)
        let scene = CGRect(origin:.zero,size:frame.image.studioSize)
        let art = frame.art.applying(display)
        let surface = CGRect.filmUnit.applying(frame.transform).applying(display)
        if doc.cropping {
            FilmHandles(area:doc.edit.crop,surface:scene.applying(display),tint:.white,shade:true) { next in
                doc.alter("crop") { $0.crop = next }
            }
        } else if doc.pane == .camera,let lens = frame.lens {
            let ratio = 1/scene.width,height = 1/scene.height
            let box = lens.applying(.init(scaleX:ratio,y:height))
            FilmHandles(area:box,surface:scene.applying(display),tint:.white,scalable:false) { next in
                doc.alter("lens") { edit in
                    let current = doc.signals.camera(frame.time)
                    if edit.style.cameraPos == nil,let current { edit.style.cameraSize = current.size }
                    edit.style.cameraPos = CGPoint(x:next.midX,y:next.midY)
                }
            }
        } else if let item = doc.focus,frame.time >= item.start,frame.time <= item.end {
            let tint = StudioInk.rgb(item.effect.color)
            if item.effect == .zoom && !item.follow {
                ZStack {
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .frame(width:art.width,height:art.height).position(x:art.midX,y:art.midY)
                        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("film.scene")).onChanged { drag in
                            // The picture moves to its new center at once. The mouse counts in the one that it pressed.
                            let surface = pressed ?? surface;pressed = surface
                            let x = min(1,max(0,(drag.location.x-surface.minX)/max(1,surface.width)))
                            let y = min(1,max(0,(drag.location.y-surface.minY)/max(1,surface.height)))
                            doc.modify(item.id,group:"focus") { $0.focus = CGPoint(x:x,y:y) }
                        }.onEnded { _ in pressed = nil })
                    Image(systemName:"scope").font(.system(size:24,weight:.medium)).foregroundStyle(.white)
                        .background(tint.opacity(0.6),in:Circle()).shadow(radius:3)
                        .position(item.focus.applying(frame.transform).applying(display)).allowsHitTesting(false)
                }
            } else if [.title,.mask,.caption].contains(item.effect) {
                FilmHandles(area:item.area,surface:item.effect == .mask ? surface:art,tint:tint) { next in
                    doc.modify(item.id,group:item.id.uuidString) { $0.area = next }
                }
            }
        }
    }
    private func task(_ name:String) -> some View {
        VStack(spacing:14) {
            HStack {
                Text(name).font(.system(size:13,weight:.semibold))
                Spacer()
                if let progress = doc.progress { Text("\(Int(progress*100))%").monospacedDigit() }
                else { ProgressView().controlSize(.small) }
            }
            if let progress = doc.progress { ProgressView(value:progress) }
            Button(tr("Скасувати","Cancel")) { doc.cancelWork() }.controlSize(.small)
        }.padding(18).frame(width:260).modifier(FilmGlass(radius:18)).shadow(radius:16)
    }
}
