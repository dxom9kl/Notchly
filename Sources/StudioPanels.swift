import SwiftUI
import AppKit

struct StudioColorPanel:View {
    @ObservedObject var doc:StudioDocument
    var fill = false
    private var channel:WritableKeyPath<StudioStyle,UInt32> { fill ? \.fillColor:\.color }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text(tr("Колір","Color")).font(.headline)
                Spacer()
                Text(String(format:"#%06X",doc.style[keyPath:channel])).monospaced().foregroundStyle(.secondary).textSelection(.enabled)
                ColorPicker("",selection:Binding(get:{StudioInk.rgb(doc.style[keyPath:channel])},
                                                set:{doc.updateStyle(channel,StudioInk.hex($0),group:"color")}),supportsOpacity:false)
                    .labelsHidden().frame(width:33)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(29)),count:6),spacing:9) {
                ForEach(doc.palette,id:\.self) { rgb in
                    Button { doc.updateStyle(channel,rgb) } label:{
                        Circle().fill(StudioInk.rgb(rgb)).frame(width:23,height:23)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.16)))
                            .padding(2).overlay(Circle().strokeBorder(doc.style[keyPath:channel] == rgb ? Color.primary:.clear,lineWidth:1.5))
                    }.buttonStyle(.plain).help(String(format:"#%06X",rgb))
                }
                Button {
                    let color = doc.style[keyPath:channel]
                    if !doc.palette.contains(color) { doc.palette = [color]+doc.palette.prefix(11) }
                } label:{ Image(systemName:"plus.circle").font(.title2).frame(width:26,height:26) }
                    .buttonStyle(.plain).help(tr("Запам’ятати колір","Keep color","Запомнить цвет"))
            }
        }.padding(17).frame(width:257).onDisappear { doc.end() }
    }
}

struct StudioLayers:View {
    @ObservedObject var doc:StudioDocument
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(tr("Шари","Layers","Слои")).font(.headline)
                Spacer()
                Text("\(doc.page.layers.count)").foregroundStyle(.secondary)
            }
            Divider()
            if doc.page.layers.isEmpty {
                Text(tr("Додай фігуру або текст.","Add a shape or text.","Добавь фигуру или текст."))
                    .font(.callout).foregroundStyle(.secondary).frame(height:84)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:4) {
                        ForEach(Array(doc.page.layers.reversed())) { layer in
                            HStack(spacing:6) {
                                Button {
                                    if !layer.locked && !layer.hidden {
                                        var ids = NSEvent.modifierFlags.contains(.shift) ? doc.selection:[]
                                        if ids.contains(layer.id) { ids.remove(layer.id) }
                                        else { ids.insert(layer.id) }
                                        doc.select(ids)
                                    }
                                } label:{
                                    HStack {
                                        Image(systemName:layer.tool.symbol).foregroundStyle(StudioInk.rgb(layer.style.color)).frame(width:19)
                                        Text(layer.displayName).lineLimit(1)
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }
                                Button { doc.modify(layer.id) { $0.locked.toggle() } } label:{
                                    Image(systemName:layer.locked ? "lock.fill":"lock.open").frame(width:19)
                                }.help(tr("Блокування","Lock","Блокировка"))
                                Button { doc.modify(layer.id) { $0.hidden.toggle() } } label:{
                                    Image(systemName:layer.hidden ? "eye.slash":"eye").frame(width:19)
                                }.help(tr("Видимість","Visibility","Видимость"))
                            }.padding(7).buttonStyle(.plain)
                                .background(.blue.opacity(doc.selection.contains(layer.id) ? 0.25:0),in:.rect(cornerRadius:7))
                        }
                    }
                }.frame(height:min(CGFloat(doc.page.layers.count)*35,330))
            }
            HStack(spacing:6) {
                StudioButton(symbol:"square.2.layers.3d.top.filled",title:tr("На передній план","Bring to front","На передний план")) { doc.order(true) }
                StudioButton(symbol:"square.2.layers.3d.bottom.filled",title:tr("На задній план","Send to back","На задний план")) { doc.order(false) }
                Spacer()
                StudioButton(symbol:"plus.square.on.square",title:tr("Дублювати","Duplicate")) { doc.duplicate() }
                StudioButton(symbol:"trash",title:tr("Видалити","Delete")) { doc.delete() }
            }.disabled(doc.selection.isEmpty)
        }.padding(14).frame(width:285).preferredColorScheme(.dark)
    }
}

struct StudioSlider:View {
    let name:String
    let span:ClosedRange<CGFloat>
    @Binding var value:CGFloat
    var suffix = ""
    var multiplier:CGFloat = 1
    var end:()->Void = {}
    var body:some View {
        HStack(spacing:10) {
            Text(name).font(.system(size:12,weight:.medium)).frame(width:112,alignment:.leading)
            Slider(value:$value,in:span,onEditingChanged:{ if !$0 { end() } }).controlSize(.small)
            Text("\(Int((value*multiplier).rounded()))"+suffix).font(.system(size:11,weight:.medium))
                .monospacedDigit().foregroundStyle(.secondary).frame(width:43,alignment:.trailing)
        }.frame(height:20)
    }
}

struct StudioAdjust:View {
    @ObservedObject var doc:StudioDocument
    private func bind<T>(_ key:WritableKeyPath<StudioCorrection,T>) -> Binding<T> {
        Binding(get:{doc.page.correction[keyPath:key]},set:{ value in
            doc.mutate(group:"correction."+String(describing:key)) { $0.correction[keyPath:key] = value }
        })
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text(tr("Корекція","Adjust","Коррекция")).font(.headline)
                Spacer()
                Button(tr("Скинути","Reset")) { doc.mutate { $0.correction = StudioCorrection() } }
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:4),spacing:10) {
                ForEach(StudioLook.allCases,id:\.self) { look in
                    let chosen = doc.page.correction.look == look
                    Button {
                        doc.mutate { $0.correction.look = look }
                    } label:{
                        VStack(spacing:4) {
                            StudioFilterThumb(source:doc.page.sensitive ? (StudioPaint.swatch(30) ?? doc.canvas.image):doc.canvas.image,look:look).frame(height:48)
                                .clipShape(.rect(cornerRadius:7))
                                .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(chosen ? StudioInk.blue:.clear,lineWidth:2))
                            Text(look.title).font(.system(size:10.5,weight:chosen ? .semibold:.regular))
                                .foregroundStyle(chosen ? .primary:.secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }
            Divider()
            StudioSlider(name:tr("Яскравість","Brightness"),span:-0.5...0.5,value:bind(\.brightness),multiplier:100,end:doc.end)
            StudioSlider(name:tr("Контраст","Contrast","Контраст"),span:0.5...2,value:bind(\.contrast),multiplier:100,end:doc.end)
            StudioSlider(name:tr("Насиченість","Saturation","Насыщенность"),span:0...2,value:bind(\.saturation),multiplier:100,end:doc.end)
            StudioSlider(name:tr("Різкість","Sharpness","Резкость"),span:0...2,value:bind(\.sharpness),multiplier:100,end:doc.end)
        }.frame(width:302).padding(17).onDisappear { doc.end() }
    }
}

private struct StudioFilterThumb:View {
    let source:CGImage
    let look:StudioLook
    @State private var image:CGImage?
    var body:some View {
        GeometryReader { area in
            if let image {
                Image(decorative:image,scale:1).resizable().scaledToFill().frame(width:area.size.width,height:area.size.height)
            } else { Color.secondary.opacity(0.12) }
        }.task {
            let photo = source,mode = look
            image = await Task.detached(priority:.utility) {
                guard let small = StudioRaster.scaled(photo,by:min(1,166/CGFloat(max(photo.width,photo.height)))) else { return nil as CGImage? }
                return StudioRaster.corrected(small,StudioCorrection(look:mode))
            }.value
        }
    }
}

struct StudioFrames:View {
    @ObservedObject var doc:StudioDocument
    private func bind<T>(_ key:WritableKeyPath<StudioFrame,T>) -> Binding<T> {
        Binding(get:{ doc.page.frame[keyPath:key] },set:{ value in
            doc.mutate(group:"frame."+String(describing:key)) { $0.frame[keyPath:key] = value }
        })
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("",selection:bind(\.kind)) {
                ForEach(StudioFrame.Kind.allCases,id:\.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }.pickerStyle(.segmented).labelsHidden()
            if doc.page.frame.kind != .plain {
                StudioSwatches(frame:doc.page.frame) { index in
                    doc.mutate { page in
                        page.frame.custom = nil;page.frame.background = index;page.frame.transparent = false
                    }
                }
                HStack {
                    Button { doc.command(.backdrop) } label:{
                        Label(tr("Свій фон","Custom background","Свой фон"),systemImage:"photo")
                    }
                    Spacer()
                    Toggle(tr("Прозорий","Transparent","Прозрачный"),isOn:bind(\.transparent))
                }.controlSize(.small)
                Divider()
                StudioSlider(name:tr("Відступ","Padding","Отступ"),span:0...0.45,value:bind(\.padding),suffix:"%",multiplier:100,end:doc.end)
                StudioSlider(name:tr("Кути","Corners","Углы"),span:0...0.22,value:bind(\.radius),suffix:"%",multiplier:100,end:doc.end)
                StudioSlider(name:tr("Тінь","Shadow","Тень"),span:0...1,value:bind(\.shadow),suffix:"%",multiplier:100,end:doc.end)
                StudioSlider(name:tr("Контур","Border","Обводка"),span:0...24,value:bind(\.border),end:doc.end)
                if doc.page.frame.custom != nil {
                    StudioSlider(name:tr("Розмиття","Blur"),span:0...100,value:bind(\.blur),end:doc.end)
                }
                if doc.page.frame.kind == .window {
                    Toggle(tr("Темний заголовок","Dark title bar","Тёмный заголовок"),isOn:bind(\.dark))
                }
            }
        }.frame(width:308).padding(16).onDisappear { doc.end() }
            .onAppear {
                if doc.page.frame.kind == .plain {
                    doc.mutate { $0.frame.kind = doc.capturedWindow ? .card:.window }
                }
            }
    }
}

struct StudioSwatches:View {
    let frame:StudioFrame
    var select:(Int)->Void
    var body:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:8),spacing:5) {
            ForEach(0..<48,id:\.self) { index in
                let chosen = frame.custom == nil && !frame.transparent && index == frame.background
                Button { select(index) } label:{
                    if let chip = StudioPaint.swatch(index,mini:true) {
                        Image(decorative:chip,scale:2).resizable().frame(height:31)
                            .clipShape(.rect(cornerRadius:6))
                            .overlay {
                                if chosen {
                                    Image(systemName:"checkmark").font(.system(size:12,weight:.bold))
                                        .foregroundStyle(.white).shadow(radius:2)
                                }
                            }.overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.white.opacity(chosen ? 0.9:0.12),lineWidth:chosen ? 1.5:0.5))
                    }
                }.buttonStyle(.plain).accessibilityLabel(tr("Фон \(index+1)","Background \(index+1)","Фон \(index+1)"))
            }
        }
    }
}
