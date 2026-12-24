import SwiftUI
import AppKit

enum StudioInk {
    static func on(_ rgb:UInt32) -> Color { StudioSkin.darkInk(on:rgb) ? .black:.white }
    static func scheme(_ rgb:UInt32) -> ColorScheme { StudioSkin.darkInk(on:rgb) ? .light:.dark }
    static let panel = Color(white:0.134)
    static let stroke = Color.white.opacity(0.075)
    static let blue = Color(red:0.025,green:0.53,blue:0.98)
    static func rgb(_ value:UInt32) -> Color { Color(cgColor:StudioRaster.color(value)) }
    static func hex(_ value:Color) -> UInt32 {
        let color = NSColor(value).usingColorSpace(.sRGB) ?? .black
        func channel(_ x:CGFloat) -> UInt32 { UInt32(max(0,min(255,(x*255).rounded()))) }
        return channel(color.redComponent)<<16 | channel(color.greenComponent)<<8 | channel(color.blueComponent)
    }
}

private struct StudioSkinKey:EnvironmentKey {
    static let defaultValue = StudioSkin.standard
}
extension EnvironmentValues {
    var studioSkin:StudioSkin {
        get { self[StudioSkinKey.self] }
        set { self[StudioSkinKey.self] = newValue }
    }
}

struct StudioPlate:ViewModifier {
    @Environment(\.studioSkin) private var skin
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var margin:CGFloat = 4
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:10,style:.continuous)
        content.padding(margin)
            .background {
                let tint = StudioInk.rgb(skin.panel)
                if opaque {
                    shape.fill(tint)
                } else {
                    shape.fill(.regularMaterial)
                        .overlay(shape.fill(tint.opacity(0.90)))
                        .overlay(shape.fill(LinearGradient(colors:[.white.opacity(0.055),.clear],startPoint:.top,endPoint:.bottom)))
                }
            }
            .overlay(shape.strokeBorder(StudioInk.on(skin.panel).opacity(0.09)))
    }
}

struct StudioButton:View {
    let symbol:String
    let title:String
    var chosen = false
    var tint:Color = .primary
    var edge:CGFloat = 31
    var size:CGFloat = 14
    let action:()->Void
    @State private var hot = false
    @Environment(\.studioSkin) private var skin
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size,weight:.medium))
                .foregroundStyle(chosen ? StudioInk.on(skin.accent):tint)
                .frame(width:edge,height:edge)
                .background(chosen ? StudioInk.rgb(skin.accent):StudioInk.on(skin.panel).opacity(hot && enabled ? 0.12:0),in:.rect(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).opacity(enabled ? 1:0.32)
            .onHover { hot = $0 }.accessibilityAddTraits(chosen ? .isSelected:[])
    }
}

struct StudioEditor:View {
    @ObservedObject var doc:StudioDocument
    @State private var frameOpen = false
    @State private var adjustmentOpen = false
    @State private var layersOpen = false
    @State private var colorOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body:some View {
        VStack(spacing:0) {
            top
            GeometryReader { geo in
                let wide = geo.size.width > 928
                let edge:CGFloat = wide ? 31:geo.size.width > 792 ? 28:25
                VStack(spacing:5) {
                    HStack(alignment:.top,spacing:4) {
                        StudioBoard(document:doc)
                            .overlay(alignment:.top) {
                                if let message = doc.message { hint(message) }
                                else if doc.processing || doc.busy {
                                    HStack(spacing:8) {
                                        ProgressView().controlSize(.small)
                                        if let cancel = doc.cancel {
                                            Button(tr("Скасувати","Cancel"),action:cancel).controlSize(.small)
                                        }
                                    }.padding(9).background(.ultraThinMaterial,in:Capsule()).padding(8)
                                }
                            }
                        let keySize:CGFloat = geo.size.height >= 532 ? 32:26
                        ViewThatFits(in:.vertical) {
                            actions(edge:keySize).fixedSize()
                            ScrollView(.vertical,showsIndicators:false) { actions(edge:keySize) }
                                .frame(width:keySize+10)
                        }.padding(.top,10).padding(.trailing,8)
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    fitting { drawing(edge:edge) }
                        .frame(height:edge+8)
                    fitting { StudioProperties(doc:doc).modifier(StudioPlate(margin:4)) }
                        .frame(height:37)
                }.padding(.bottom,8)
            }
        }
        .background(StudioInk.rgb(doc.skin.canvas))
        .preferredColorScheme(StudioInk.scheme(doc.skin.panel))
        .environment(\.colorScheme,StudioInk.scheme(doc.skin.panel))
        .environment(\.studioSkin,doc.skin)
        .tint(StudioInk.rgb(doc.skin.tint))
        .animation(reduce ? nil:.easeOut(duration:0.13),value:doc.current)
    }

    private func fitting<C:View>(@ViewBuilder content:()->C) -> some View {
        ViewThatFits(in:.horizontal) {
            content().fixedSize(horizontal:true,vertical:false)
            ScrollView(.horizontal,showsIndicators:false) { content() }.padding(.horizontal,10)
        }
    }

    private func hint(_ message:String) -> some View {
        Text(message).font(.system(size:12,weight:.medium))
            .foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal,15).padding(.vertical,8)
            .background(.black.opacity(0.76),in:Capsule()).padding(.top,6).allowsHitTesting(false)
    }
    private var top:some View {
        let size = doc.page.map.size
        return HStack(spacing:6) {
            Text(doc.name).lineLimit(1).truncationMode(.middle)
                .font(.system(size:12,weight:.semibold)).foregroundStyle(StudioInk.on(doc.skin.panel).opacity(0.82))
            if doc.dirty { Circle().fill(.secondary).frame(width:5,height:5).accessibilityLabel(tr("Не збережено","Unsaved","Не сохранено")) }
            Spacer()
            Text("\(Int(size.width.rounded())) × \(Int(size.height.rounded()))")
                .font(.system(size:11,weight:.medium)).monospacedDigit().foregroundStyle(.secondary)
            thinLine
            StudioButton(symbol:"minus",title:tr("Зменшити","Zoom out","Уменьшить"),edge:25,size:11) { zoom(0.8) }
            Button { doc.resetView() } label:{
                Text(doc.fit ? tr("Вписати","Fit","Вписать"):"\(Int((doc.zoom*doc.page.scale*100).rounded()))%")
                    .monospacedDigit().font(.system(size:11.5,weight:.medium)).frame(minWidth:48)
            }.buttonStyle(.plain).help("⌘0")
            StudioButton(symbol:"plus",title:tr("Збільшити","Zoom in","Увеличить"),edge:25,size:11) { zoom(1.25) }
            thinLine
            StudioButton(symbol:"square.3.layers.3d",title:tr("Шари","Layers","Слои"),
                         chosen:layersOpen,edge:25,size:13) { layersOpen.toggle() }
                .popover(isPresented:$layersOpen) { StudioLayers(doc:doc) }
            Menu {
                ForEach(doc.actions) { item in
                    if item != .close {
                        Button { execute(item) } label:{ Label(item.title,systemImage:item.symbol) }
                    }
                }
            } label:{ Image(systemName:"ellipsis.circle").font(.system(size:15)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(tr("Дії","Actions","Действия"))
        }.padding(.leading,86).padding(.trailing,12).frame(height:36)
            .background(StudioInk.rgb(doc.skin.panel))
    }
    private func zoom(_ factor:CGFloat) {
        doc.zoomBy?(factor)
    }
    private var thinLine:some View { Color.primary.opacity(0.15).frame(width:1,height:16).padding(.horizontal,3) }
    private func execute(_ action:StudioAction) { doc.finishText();doc.command(action) }
    private func actions(edge:CGFloat) -> some View {
        let enabled = doc.actions.filter { ![.backdrop,.addImage,.paste].contains($0) }
        return VStack(spacing:1) {
            ForEach(enabled) { action in
                StudioButton(symbol:action.symbol,title:action.title,edge:edge,size:14) { execute(action) }
                    .disabled(doc.busy && action != .close)
                    .contextMenu {
                        if action == .save || action == .copy {
                            Button(StudioAction.project.title) { execute(.project) }
                            Button(StudioAction.paste.title) { execute(.paste) }
                        }
                    }
            }
        }.modifier(StudioPlate())
    }
    @ViewBuilder private func drawing(edge:CGFloat) -> some View {
        HStack(spacing:1) {
            ForEach(doc.tools) { tool in
                StudioButton(symbol:tool.symbol,title:tool.title+"   "+(doc.keys[tool] ?? tool.key).uppercased(),
                             chosen:doc.tool == tool,edge:edge,size:min(15,edge*0.51)) {
                    doc.finishText();doc.choose(tool)
                }
            }
            Button { colorOpen.toggle() } label:{
                RoundedRectangle(cornerRadius:5).fill(StudioInk.rgb(doc.style.color))
                    .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(.white.opacity(0.3)))
                    .frame(width:edge-10,height:edge-10).frame(width:edge,height:edge).contentShape(Rectangle())
            }.buttonStyle(.plain).help(tr("Колір","Color"))
                .popover(isPresented:$colorOpen) { StudioColorPanel(doc:doc) }
            thinLine
            StudioButton(symbol:"arrow.uturn.backward",title:tr("Скасувати дію","Undo","Отменить действие")+"   ⌘Z",edge:edge) { doc.undo() }
                .disabled(doc.edits.past.isEmpty)
            StudioButton(symbol:"arrow.uturn.forward",title:tr("Повторити","Redo","Повторить")+"   ⇧⌘Z",edge:edge) { doc.redo() }
                .disabled(doc.edits.future.isEmpty)
            thinLine
            StudioButton(symbol:"circle.righthalf.filled",title:tr("Інверсія","Invert","Инверсия"),
                         chosen:doc.page.correction.invert,edge:edge) { doc.mutate { $0.correction.invert.toggle() } }
            StudioButton(symbol:"slider.horizontal.3",title:tr("Корекція","Adjust","Коррекция"),
                         chosen:adjustmentOpen,tint:doc.page.correction != StudioCorrection() ? .orange:.primary,edge:edge) { adjustmentOpen.toggle() }
                .popover(isPresented:$adjustmentOpen) { StudioAdjust(doc:doc) }
            StudioButton(symbol:"sparkles",title:tr("Оформлення","Frame","Оформление"),
                         chosen:frameOpen,tint:doc.page.frame.kind == .plain ? .primary:.orange,edge:edge) { frameOpen.toggle() }
                .popover(isPresented:$frameOpen) { StudioFrames(doc:doc) }
            StudioButton(symbol:"person.crop.circle.dashed",title:tr("Видалити фон","Remove background","Убрать фон"),
                         chosen:doc.page.correction.cutout,edge:edge) { doc.mutate { $0.correction.cutout.toggle() } }
        }.modifier(StudioPlate())
    }
}
