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

private struct StudioFloatingKey:EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    fileprivate var floatingStudio:Bool {
        get { self[StudioFloatingKey.self] }
        set { self[StudioFloatingKey.self] = newValue }
    }
}

/// Keep material bounded by the controls so the space around the capture
/// remains clear, including when Reduce Transparency is enabled.
private struct StudioGlass:ViewModifier {
    @Environment(\.studioSkin) private var skin
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content:Content) -> some View {
        let tint = StudioInk.rgb(skin.panel)
        let shape = Capsule()
        Group {
            if opaque {
                content.background(tint,in:shape)
            } else if #available(macOS 26, *) {
                // The system can switch the foreground of individual symbols
                // inside glass. Put it behind the controls to keep the skin's ink.
                content.background {
                    shape.fill(.clear)
                        .glassEffect(.regular,in:shape)
                        .overlay(shape.fill(tint.opacity(0.54)))
                        .allowsHitTesting(false)
                }
            } else {
                content.background(.thinMaterial,in:shape)
                    .background(tint.opacity(0.48),in:shape)
            }
        }
        .overlay {
            shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.23),.white.opacity(0.025),.white.opacity(0.12)],
                                              startPoint:.top,endPoint:.bottom),lineWidth:0.8)
                .allowsHitTesting(false)
        }
        .shadow(color:.black.opacity(0.19),radius:4,y:2)
    }
}

/// Only the grip moves the window. A drag on the image still annotates it.
private struct StudioMoveHandle:NSViewRepresentable {
    final class Grip:NSView {
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }
        override func mouseDown(with event:NSEvent) { window?.performDrag(with:event) }
    }
    func makeNSView(context:Context) -> Grip { Grip() }
    func updateNSView(_ view:Grip,context:Context) {}
}

struct StudioPlate:ViewModifier {
    @Environment(\.studioSkin) private var skin
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.floatingStudio) private var floating
    var margin:CGFloat = 4
    func body(content:Content) -> some View {
        if floating {
            content.padding(margin).modifier(StudioGlass())
        } else {
            panel(content)
        }
    }
    private func panel(_ content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:10,style:.continuous)
        return content.padding(margin)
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
    @Environment(\.floatingStudio) private var floating
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var opaque

    @ViewBuilder private var surface:some View {
        let accent = StudioInk.rgb(skin.accent)
        let ink = StudioInk.on(skin.panel)
        let active = hot && enabled
        if floating {
            let fill = chosen ? accent:ink.opacity(active ? 0.18:0.038)
            Circle().fill(fill)
                .overlay {
                    if !opaque {
                        Circle().fill(LinearGradient(colors:[.white.opacity(chosen ? 0.19:0.047),.clear],
                                                     startPoint:.top,endPoint:.center))
                    }
                }
                .overlay(Circle().strokeBorder(.white.opacity(chosen ? 0.36:active ? 0.22:0.045),lineWidth:0.7))
                .shadow(color:chosen ? accent.opacity(0.34):.clear,radius:3,y:1)
                .scaleEffect(active ? 1:0.92)
                .animation(reduce ? nil:.easeOut(duration:0.12),value:active)
                .allowsHitTesting(false)
        } else {
            RoundedRectangle(cornerRadius:6).fill(chosen ? accent:ink.opacity(active ? 0.12:0))
        }
    }

    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size,weight:.medium))
                .foregroundStyle(chosen ? StudioInk.on(skin.accent):tint)
                .frame(width:edge,height:edge)
                .background { surface }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).opacity(enabled ? 1:0.32)
            .onHover { hot = $0 }.accessibilityAddTraits(chosen ? .isSelected:[])
    }
}

struct StudioEditor:View {
    @ObservedObject var doc:StudioDocument
    var floating = false
    @State private var frameOpen = false
    @State private var adjustmentOpen = false
    @State private var layersOpen = false
    @State private var colorOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body:some View {
        Group {
            if floating { capture } else { workspace }
        }
        .environment(\.floatingStudio,floating)
        .preferredColorScheme(StudioInk.scheme(doc.skin.panel))
        .environment(\.colorScheme,StudioInk.scheme(doc.skin.panel))
        .environment(\.studioSkin,doc.skin)
        .tint(StudioInk.rgb(doc.skin.tint))
        .animation(reduce ? nil:.easeOut(duration:0.13),value:doc.current)
    }

    private var workspace:some View {
        VStack(spacing:0) {
            top
            GeometryReader { geo in
                let wide = geo.size.width > 928
                let edge:CGFloat = wide ? 31:geo.size.width > 792 ? 28:25
                VStack(spacing:5) {
                    HStack(alignment:.top,spacing:4) {
                        board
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
    }

    private var board:some View {
        StudioBoard(document:doc,floating:floating)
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
    }

    /// Fit the board to the image and keep both tool rows next to it. When
    /// zoomed, the board uses all available space for panning instead.
    private var capture:some View {
        GeometryReader { geo in
            let width = max(1,geo.size.width-20)
            let edge:CGFloat = width >= 820 ? 32:width >= 745 ? 28:25
            let header:CGFloat = 40
            let footer = edge + 8 + 8 + 38
            let height = max(1,geo.size.height-header-footer-20)
            let bounds = CGRect(x:0,y:0,width:width,height:height)
            let fit = StudioViewport(bounds:bounds,page:doc.page).image
            VStack(spacing:0) {
                captureActions(width:width)
                    .frame(height:header)
                board
                    .frame(width:doc.fit ? min(width,fit.width+40):width,
                           height:doc.fit ? min(height,fit.height+40):height)
                VStack(spacing:8) {
                    fitting { drawing(edge:edge) }
                        .frame(height:edge+8)
                    fitting {
                        StudioProperties(doc:doc).padding(.horizontal,7).modifier(StudioPlate())
                    }.frame(height:38)
                }.frame(height:footer)
            }
            .frame(width:width)
            .position(x:geo.size.width/2,y:geo.size.height/2)
        }
    }

    private func captureActions(width:CGFloat) -> some View {
        let edge:CGFloat = width < 700 ? 27:31
        let compact = width < 600
        let size = doc.page.map.size
        return HStack(spacing:8) {
            HStack(spacing:1) {
                VStack(spacing:2.5) {
                    ForEach(0..<3,id:\.self) { _ in
                        HStack(spacing:2.5) {
                            Circle().frame(width:2.5,height:2.5)
                            Circle().frame(width:2.5,height:2.5)
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .frame(width:24,height:30)
                .overlay { StudioMoveHandle() }
                .help(tr("Перетягни, щоб пересунути знімок","Drag to move the screenshot","Перетащи, чтобы переместить снимок"))
                zoomControls
            }.padding(.horizontal,4).frame(height:40).modifier(StudioGlass())
                .help("\(Int(size.width.rounded())) × \(Int(size.height.rounded()))")
            if !compact {
                HStack(spacing:1) {
                    ForEach(visibleActions.filter { $0 != .close }) { action in
                        actionButton(action,edge:edge)
                    }
                }.modifier(StudioPlate())
            }
            HStack(spacing:3) {
                if compact {
                    ForEach(visibleActions.filter { $0 == .save || $0 == .copy }) { action in
                        actionButton(action,edge:edge)
                    }
                }
                layerControls
                thinLine
                StudioButton(symbol:"xmark",title:StudioAction.close.title,edge:edge,size:13) { execute(.close) }
                    .overlay(alignment:.topTrailing) {
                        if doc.dirty {
                            Circle().fill(StudioInk.rgb(doc.skin.accent)).frame(width:6,height:6)
                                .accessibilityLabel(tr("Не збережено","Unsaved","Не сохранено"))
                                .allowsHitTesting(false)
                        }
                    }
            }.padding(.horizontal,5).frame(height:40).modifier(StudioGlass())
        }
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
            zoomControls
            thinLine
            layerControls
        }.padding(.leading,86).padding(.trailing,12).frame(height:36)
            .background(StudioInk.rgb(doc.skin.panel))
    }
    @ViewBuilder private var zoomControls:some View {
        StudioButton(symbol:"minus",title:tr("Зменшити","Zoom out","Уменьшить"),edge:25,size:11) { zoom(0.8) }
        Button { doc.resetView() } label:{
            Text(doc.fit ? tr("Вписати","Fit","Вписать"):"\(Int((doc.zoom*doc.page.scale*100).rounded()))%")
                .monospacedDigit().font(.system(size:11.5,weight:.medium)).frame(minWidth:48)
        }.buttonStyle(.plain).help("⌘0")
        StudioButton(symbol:"plus",title:tr("Збільшити","Zoom in","Увеличить"),edge:25,size:11) { zoom(1.25) }
    }
    @ViewBuilder private var layerControls:some View {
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
    }
    private func zoom(_ factor:CGFloat) {
        doc.zoomBy?(factor)
    }
    private var thinLine:some View { Color.primary.opacity(0.15).frame(width:1,height:16).padding(.horizontal,3) }
    private func execute(_ action:StudioAction) { doc.finishText();doc.command(action) }
    private var visibleActions:[StudioAction] {
        doc.actions.filter { ![.backdrop,.addImage,.paste].contains($0) }
    }
    private func actionButton(_ action:StudioAction,edge:CGFloat) -> some View {
        StudioButton(symbol:action.symbol,title:action.title,edge:edge,size:14) { execute(action) }
            .disabled(doc.busy && action != .close)
            .contextMenu {
                if action == .save || action == .copy {
                    Button(StudioAction.project.title) { execute(.project) }
                    Button(StudioAction.paste.title) { execute(.paste) }
                }
            }
    }
    private func actions(edge:CGFloat) -> some View {
        VStack(spacing:1) {
            ForEach(visibleActions) { action in actionButton(action,edge:edge) }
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
                RoundedRectangle(cornerRadius:floating ? edge/2:5).fill(StudioInk.rgb(doc.style.color))
                    .overlay(RoundedRectangle(cornerRadius:floating ? edge/2:5).strokeBorder(.white.opacity(0.3)))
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
