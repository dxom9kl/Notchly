import SwiftUI

struct FilmLanes {
    struct Lane {
        var blocks:[FilmBlock] = []
        var end:Double { blocks.last?.end ?? 0 }
    }
    let rows:[Lane]
    static let height:CGFloat = 24
    static let strip:CGFloat = 39
    static let gap:CGFloat = 8

    init(_ blocks:[FilmBlock]) {
        var all = [Lane]()
        let groups = [Set([FilmEffect.zoom]),Set([.rate,.hold,.cut]),Set([.title,.mask]),Set([.caption])]
        let order = blocks.sorted { $0.start < $1.start }
        for effects in groups {
            var lanes = [Lane]()
            for item in order where effects.contains(item.effect) {
                if let i = lanes.firstIndex(where:{ $0.end<=item.start+0.0001 }) {
                    lanes[i].blocks.append(item)
                } else { lanes.append(.init(blocks:[item])) }
            }
            if !lanes.isEmpty { all += lanes }
        }
        while all.count<3 { all.append(.init()) }
        rows = all
    }
    static func title(_ item:FilmBlock) -> String {
        switch item.effect {
        case .rate,.zoom:return String(format:"%.2g×",item.value)
        case .hold,.cut:return String(format:"%.1f",item.effect == .hold ? item.value:item.length)+tr(" с"," s"," с")
        case .title,.caption:return String(item.content.prefix(34))
        case .mask:
            switch item.cover {
            case .solid:return tr("Заливка","Cover","Заливка")
            case .blur:return tr("Розмиття","Blur","Размытие")
            case .pixels:return tr("Мозаїка","Pixels","Мозаика")
            }
        }
    }
    enum Drag { case leading,trailing,move }
    static func moved(_ item:FilmBlock,edge:Drag,delta:Double,duration:Double,step:Double) -> FilmBlock {
        var updated = item
        let minimum = min(item.length,item.effect == .zoom ? 0.3:max(0.012,step))
        switch edge {
        case .leading:updated.start = max(0,min(item.end-minimum,item.start+delta))
        case .trailing:updated.end = min(duration,max(item.start+minimum,item.end+delta))
        case .move:
            updated.start = min(duration-item.length,max(0,item.start+delta))
            updated.end = min(duration,updated.start+item.length)
        }
        return updated
    }
    var height:CGFloat { CGFloat(rows.count)*Self.height }
    var shown:CGFloat { min(height,Self.height*4) }
}

private struct FilmStrip:View {
    @ObservedObject var doc:FilmDocument
    @ObservedObject var player:FilmTransport
    let width:CGFloat
    let tint:Color
    private var start:CGFloat { width*doc.edit.start/doc.duration }
    private var end:CGFloat { width*doc.edit.end/doc.duration }
    @State private var grabbed:Double?
    var body:some View {
        let strips = player.strips,levels = player.waveform
        ZStack(alignment:.topLeading) {
            Canvas { context,size in
                let rect = CGRect(origin:.zero,size:size)
                context.fill(Path(rect),with:.color(.white.opacity(0.12)))
                if !strips.isEmpty {
                    let n = max(1,Int(size.width/62))
                    let w = size.width/CGFloat(n)
                    for i in 0..<n {
                        let photo = strips[i*strips.count/n]
                        let box = CGRect(x:CGFloat(i)*w,y:0,width:w+0.4,height:size.height)
                        let scale = max(w/CGFloat(photo.width),size.height/CGFloat(photo.height))
                        let sw = CGFloat(photo.width)*scale,sh = CGFloat(photo.height)*scale
                        var bit = context;bit.clip(to:Path(box))
                        bit.draw(Image(decorative:photo,scale:1),in:CGRect(x:box.midX-sw/2,y:box.midY-sh/2,width:sw,height:sh))
                    }
                }
                if !levels.isEmpty && doc.showWave {
                    var bars = Path()
                    for i in stride(from:0,to:Int(size.width),by:2) {
                        let level = levels[min(levels.count-1,i*levels.count/Int(max(1,size.width)))]
                        let height = 1+level*size.height*0.45
                        bars.addRect(.init(x:CGFloat(i),y:size.height-height,width:1.6,height:height))
                    }
                    context.fill(bars,with:.color(Color.cyan.opacity(0.9)))
                }
                var disabled = Path()
                disabled.addRect(CGRect(x:0,y:0,width:start,height:size.height))
                disabled.addRect(CGRect(x:end,y:0,width:max(0,size.width-end),height:size.height))
                context.fill(disabled,with:.color(.black.opacity(0.67)))
                for block in doc.edit.blocks where block.effect == .cut {
                    let deleted = CGRect(x:width*block.start/doc.duration,y:0,width:width*block.length/doc.duration,height:size.height)
                    context.fill(Path(deleted),with:.color(Color.red.opacity(0.29)))
                    FilmStrip.hatch(deleted,&context)
                }
            }
            .frame(height:FilmLanes.strip)
            .clipShape(RoundedRectangle(cornerRadius:4))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged { event in
                player.seek(event.location.x/max(1,width)*doc.duration)
            })
            Rectangle().strokeBorder(tint,lineWidth:1.6)
                .frame(width:max(1,end-start),height:FilmLanes.strip)
                .offset(x:start).allowsHitTesting(false)
            marker(true).offset(x:start-5)
            marker(false).offset(x:end-5)
        }.frame(width:width,height:FilmLanes.strip)
    }
    static func hatch(_ box:CGRect,_ context:inout GraphicsContext) {
        var inner = context;inner.clip(to:Path(box))
        var path = Path()
        for x in stride(from:box.minX-box.height,to:box.maxX,by:7) {
            path.move(to:.init(x:x,y:box.maxY));path.addLine(to:.init(x:x+box.height,y:box.minY))
        }
        inner.stroke(path,with:.color(.white.opacity(0.21)),lineWidth:1)
    }
    private func marker(_ left:Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius:3).fill(tint)
            Image(systemName:"line.3.horizontal").font(.system(size:7,weight:.heavy)).foregroundStyle(.black.opacity(0.63))
        }.frame(width:10,height:FilmLanes.strip+6)
            .offset(y:-3)
            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.named("film.cut")).onChanged { event in
                // Counts from where the border was. A press beside its middle must not cut anything.
                let from = grabbed ?? (left ? doc.edit.start:doc.edit.end);grabbed = from
                doc.clip(start:left,time:from+event.translation.width/max(1,width)*doc.duration)
                player.seek(left ? doc.edit.start:doc.edit.end)
            }.onEnded { _ in grabbed = nil })
            .accessibilityLabel(left ? tr("Початок","Start","Начало"):tr("Кінець","End","Конец"))
    }
}

private struct FilmRows:View {
    @ObservedObject var doc:FilmDocument
    let lanes:FilmLanes
    let width:CGFloat
    @State private var dragging:(block:FilmBlock,edge:FilmLanes.Drag)?
    @State private var scrubbing = false
    @State private var pointed:UUID?
    private func block(at p:CGPoint) -> FilmBlock? {
        let row = Int(p.y/FilmLanes.height)
        return lanes.rows.indices.contains(row) ? lanes.rows[row].blocks.first { bounds($0,row).contains(p) }:nil
    }
    private func bounds(_ block:FilmBlock,_ row:Int) -> CGRect {
        CGRect(x:width*block.start/doc.duration,y:CGFloat(row)*FilmLanes.height+1,
               width:max(3,width*block.length/doc.duration),height:FilmLanes.height-2)
    }
    private func draw(_ item:FilmBlock,in rect:CGRect,context c:inout GraphicsContext) {
        let selected = doc.selected == item.id
        let tint = StudioInk.rgb(item.effect.color)
        let pill = Path(roundedRect:rect,cornerRadius:4)
        var g = c
        g.clip(to:pill)
        g.fill(pill,with:.color(tint.opacity(item.effect == .cut ? 0.49:(selected ? 0.96:0.79))))
        if item.effect == .cut { FilmStrip.hatch(rect,&g) }
        let font = Font.system(size:11,weight:.semibold)
        let label = Text(FilmLanes.title(item)).font(font).foregroundColor(.white)
        var test = g.resolve(label)
        let measured = test.measure(in:CGSize(width:700,height:20))
        let w = min(max(0,rect.width-29),measured.width)
        if rect.width>32 {
            let symbol = Image(systemName:item.effect.symbol)
            var glyph = g.resolve(symbol)
            glyph.shading = .color(.white)
            let span = w>11 ? w+16:11
            let left = rect.midX-span/2
            let factor = 12/max(1,max(glyph.size.width,glyph.size.height))
            let sw = glyph.size.width*factor,sh = glyph.size.height*factor
            g.draw(glyph,in:.init(x:left,y:rect.midY-sh/2,width:sw,height:sh))
            if w>11 {
                test.shading = .color(.white)
                var layer = g
                layer.clip(to:Path(CGRect(x:left+15,y:rect.minY,width:w+1,height:rect.height)))
                layer.draw(test,at:.init(x:left+15,y:rect.midY),anchor:.leading)
            }
        }
        if rect.width > 15 {
            for x in [rect.minX,rect.maxX-5.5] {
                let tab = CGRect(x:x,y:rect.minY,width:5.5,height:rect.height)
                g.fill(Path(tab),with:.color(.white.opacity(selected ? 1:0.8)))
                for y in [-3,0,3] {
                    let center = CGRect(x:tab.midX-0.7,y:rect.midY+CGFloat(y)-0.7,width:1.4,height:1.4)
                    g.fill(Path(ellipseIn:center),with:.color(tint))
                }
            }
        }
        if selected { g.stroke(pill,with:.color(.white),lineWidth:2.6) }
    }
    var body:some View {
        Canvas { c,_ in
            for (i,row) in lanes.rows.enumerated() {
                let box = CGRect(x:0,y:CGFloat(i)*FilmLanes.height,width:width,height:FilmLanes.height)
                c.fill(Path(box),with:.color(.white.opacity(i%2 == 0 ? 0.044:0.068)))
                for item in row.blocks { draw(item,in:bounds(item,i),context:&c) }
            }
        }
        .frame(width:width,height:lanes.height)
        .clipShape(RoundedRectangle(cornerRadius:6))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0).onChanged(drag).onEnded { _ in
            dragging = nil;scrubbing = false
        })
        .onContinuousHover { phase in if case .active(let p) = phase { pointed = block(at:p)?.id } }
        .contextMenu {
            // The block below the mouse, not the one that was chosen before.
            if let item = doc.edit.blocks.first(where:{ $0.id == pointed }) {
                Button(tr("Дублювати","Duplicate","Дублировать")) { doc.duplicate(item) }
                Button(tr("Видалити","Delete"),role:.destructive) { doc.remove(item.id) }
            }
            ForEach(FilmEffect.allCases) { kind in
                Button { doc.add(kind) } label:{ Label(kind.title,systemImage:kind.symbol) }
            }
        }
    }
    private func drag(_ event:DragGesture.Value) {
        if dragging == nil && !scrubbing {
            let p = event.startLocation
            if let item = block(at:p) {
                let box = bounds(item,Int(p.y/FilmLanes.height))
                let grip = min(8,box.width/4)
                let mode:FilmLanes.Drag = p.x<=box.minX+grip ? .leading:p.x>=box.maxX-grip ? .trailing:.move
                dragging = (item,mode);doc.select(item)
            } else { scrubbing = true;doc.selected = nil }
        }
        guard let dragging else {
            doc.transport.seek(event.location.x/max(1,width)*doc.duration)
            return
        }
        if abs(event.translation.width)>0.1 {
            let item = dragging.block
            let moved = FilmLanes.moved(item,edge:dragging.edge,delta:event.translation.width/max(width,1)*doc.duration,
                                      duration:doc.duration,step:doc.step)
            doc.modify(item.id,group:"track-"+item.id.uuidString) { $0 = moved }
            let edge = dragging.edge == .trailing ? moved.end-min(0.001,moved.length/2):moved.start+min(moved.length/2,0.1)
            doc.transport.seek(edge)
        }
    }
}

private struct FilmPlayhead:View {
    @ObservedObject var player:FilmTransport
    let width:CGFloat
    var body:some View {
        let duration = player.source.duration
        let x = width*player.time/max(0.000001,duration)
        ZStack {
            Rectangle().fill(.white).frame(width:1.2)
            VStack(spacing:0) {
                Circle().fill(.white).frame(width:8,height:8)
                Spacer()
            }
        }
        .frame(width:10)
        .shadow(color:.black.opacity(0.7),radius:1.2)
        .offset(x:x-5,y:0)
        // It stands on the border that was moved last and must not take the mouse from it. A press on the strip moves it anyway.
        .allowsHitTesting(false)
    }
}

struct FilmTracks:View {
    @ObservedObject var doc:FilmDocument
    @Environment(\.studioSkin) private var skin
    private var tint:Color { StudioInk.rgb(skin.accent) }
    var body:some View {
        let lanes = FilmLanes(doc.edit.blocks)
        let height = FilmLanes.strip+FilmLanes.gap+lanes.shown
        GeometryReader { geo in
            let width = max(1,(geo.size.width-14)*doc.scale)
            ScrollViewReader { reader in
                ScrollView(.horizontal,showsIndicators:doc.scale > 1) {
                    ZStack(alignment:.topLeading) {
                        VStack(spacing:FilmLanes.gap) {
                            FilmStrip(doc:doc,player:doc.transport,width:width,tint:tint)
                            if lanes.height>lanes.shown {
                                ScrollViewReader { rows in
                                    ScrollView(.vertical) {
                                        FilmRows(doc:doc,lanes:lanes,width:width).background(alignment:.top) {
                                            VStack(spacing:0) {
                                                ForEach(lanes.rows.indices,id:\.self) { Color.clear.frame(height:FilmLanes.height).id("lane \($0)") }
                                            }
                                        }
                                    }.frame(height:lanes.shown)
                                        // A new block has to be in sight.
                                        .onChange(of:doc.selected,initial:true) { _,id in
                                            if let row = lanes.rows.firstIndex(where:{ $0.blocks.contains { $0.id == id } }) { rows.scrollTo("lane \(row)") }
                                        }
                                }
                            } else { FilmRows(doc:doc,lanes:lanes,width:width) }
                        }
                        filmAnchors(width)
                        FilmPlayhead(player:doc.transport,width:width).frame(height:height+6).offset(y:-5)
                    }
                    .coordinateSpace(name:"film.cut").padding(.horizontal,7).padding(.vertical,6)
                }
                .onChange(of:doc.scale) { _,_ in
                    let i = Int((doc.transport.time/max(0.001,doc.duration)*40).rounded())
                    DispatchQueue.main.async { reader.scrollTo(i,anchor:.center) }
                }
            }
        }.frame(height:height+12)
    }
    @ViewBuilder private func filmAnchors(_ width:CGFloat) -> some View {
        if doc.scale>1 {
            HStack(spacing:0) {
                ForEach(0...40,id:\.self) { i in
                    Color.clear.frame(width:width/41,height:1).id(i)
                }
            }.allowsHitTesting(false)
        }
    }
}
