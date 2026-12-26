import SwiftUI
import AppKit
import ApplicationServices

extension FrozenScreen {
    var display:StudioDisplay { .init(number:displayID,frame:frame,pixels:image.studioSize) }
}

struct StudioSelection {
    var command:StudioCommand
    var image:CGImage
    var display:StudioDisplay
    var area:CGRect
    var window:FrozenScreen.Window?
    var owner:FrozenScreen.Window?
    var scale:CGFloat { CGFloat(image.width)/max(1,area.width) }
    var screenFrame:CGRect { display.desktop(area) }
    var multiple = false
    var isRegion:Bool { !multiple && (command == .region || command == .previous) }
    var sourceName:String? { window?.app ?? owner?.app }
}

enum StudioSelectMode:Int,CaseIterable {
    case window,element,manual
    var label:String {
        switch self {
        case .window:tr("Область або вікно","Area or window","Область или окно")
        case .element:tr("Елемент","Element","Элемент")
        case .manual:tr("Область","Area")
        }
    }
    var icon:String {
        switch self {
        case .window:"macwindow"
        case .element:"cursorarrow.click.2"
        case .manual:"viewfinder"
        }
    }
}

/// Ask only the selected process for geometry. Never fetch text, titles or
/// values. A slow or unsupported response leaves the window target in place.
enum StudioProbe {
    static func rect(pid:pid_t,at point:CGPoint) -> CGRect? {
        guard pid > 0,AXIsProcessTrusted(),!Task.isCancelled else { return nil }
        let process = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(process,0.08)
        var child:AXUIElement?
        guard AXUIElementCopyElementAtPosition(process,Float(point.x),Float(point.y),&child) == .success,
              let child,!Task.isCancelled else { return nil }
        AXUIElementSetMessagingTimeout(child,0.08)
        var pos:CFTypeRef?,size:CFTypeRef?
        var p = CGPoint.zero,s = CGSize.zero
        guard AXUIElementCopyAttributeValue(child,kAXPositionAttribute as CFString,&pos) == .success,
              AXUIElementCopyAttributeValue(child,kAXSizeAttribute as CFString,&size) == .success,
              let pos,let size,CFGetTypeID(pos) == AXValueGetTypeID(),CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue,.cgPoint,&p),AXValueGetValue(size as! AXValue,.cgSize,&s),
              p.x.isFinite,p.y.isFinite,s.width.isFinite,s.height.isFinite,s.width >= 4,s.height >= 4 else { return nil }
        return CGRect(origin:p,size:s)
    }
}

struct StudioSelectButtons:View {
    @ObservedObject var model:CaptureModel
    var body:some View {
        HStack(spacing:5) {
            Menu {
                ForEach([StudioCommand.region,.quick,.recognition,.scroll,.recordArea,.gif]) { command in
                    Button { model.switchCommand(command) } label:{ Label(command.title,systemImage:command.symbol) }
                }
            } label:{
                let current = model.reads ? StudioCommand.recognition:model.command ?? .region
                Label(current.title,systemImage:current.symbol)
                    .lineLimit(1).fontWeight(.semibold)
            }.menuStyle(.borderlessButton).frame(width:152)
            Menu {
                ForEach(StudioSelectMode.allCases,id:\.rawValue) { kind in
                    Button { model.selectMode = kind } label:{ Label(kind.label,systemImage:kind.icon) }
                }
            } label:{ Image(systemName:model.selectMode.icon) }.menuStyle(.borderlessButton).fixedSize()
                .help(model.selectMode.label+" · Tab")
            Divider().frame(height:16)
            StudioSizeMenu(model:model)
            icon("display",StudioCommand.display.title+" · ␣") { model.act(.whole) }
            icon("arrow.counterclockwise",StudioCommand.previous.title+" · R") { model.restore() }
            icon("viewfinder",tr("Вирівняти","Snap to edges","Привязать к краям"),on:model.snap) { model.snap.toggle() }
            icon("xmark",tr("Закрити","Close")+" · esc") { model.act(.cancel) }
        }.font(.system(size:12,weight:.medium))
    }
    private func icon(_ symbol:String,_ label:String,on:Bool = false,act:@escaping ()->Void) -> some View {
        Button(action:act) {
            Image(systemName:symbol).foregroundStyle(on ? .black:.white)
                .frame(width:27,height:26).background(on ? obLilac:Color.white.opacity(0.12),in:Capsule())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

struct StudioSizeMenu:View {
    @ObservedObject var model:CaptureModel
    var body:some View {
        Menu {
            Button(tr("Вільно","Free","Свободно")) { model.sizeSelection(.init()) }
            Section(tr("Пропорції","Aspect ratio","Пропорции")) {
                ForEach(StudioSizing.ratios,id:\.self) { value in
                    Button(value) { model.sizeSelection(.init(aspect:value)) }
                }
            }
            Section(tr("Пікселі","Pixels","Пиксели")) {
                ForEach(StudioSizing.sizes,id:\.self) { value in
                    Button(value) {
                        let size = value.split(separator:"×").compactMap { Int($0) }
                        if size.count == 2 { model.sizeSelection(.init(width:size[0],height:size[1])) }
                    }
                }
            }
            Button(tr("Свій розмір…","Custom size…","Свой размер…")) { model.customSize() }
        } label:{
            let size = model.sizing
            Text(size.fixed ? "\(size.width)×\(size.height)" : (size.aspect.isEmpty ? tr("Вільно","Free","Свободно"):size.aspect))
                .font(.system(size:11,weight:.medium)).lineLimit(1).monospacedDigit()
        }.menuStyle(.borderlessButton).frame(width:95)
    }
}

struct StudioConfirmBar:View {
    @ObservedObject var model:CaptureModel
    var body:some View {
        HStack(spacing:9) {
            StudioSizeMenu(model:model)
            Button { model.align() } label:{ Image(systemName:"scope") }
                .help(tr("Уточнити межі","Refine bounds","Уточнить границы")+" · A")
            Button { model.switchCommand(.recognition);model.act(.done) } label:{ Image(systemName:"text.viewfinder") }
                .help(StudioCommand.recognition.title)
            Button { model.switchCommand(.quick);model.act(.done) } label:{ Image(systemName:"bolt.fill") }
                .help(StudioCommand.quick.title)
            Divider().frame(height:17)
            Button { model.act(.done) } label:{
                HStack(spacing:4) {
                    Text(model.command?.recording == true ? tr("Запис","Record","Запись"):tr("Далі","Continue","Дальше"))
                    Image(systemName:"return")
                }.font(.system(size:12,weight:.bold)).foregroundStyle(.black)
                    .padding(.horizontal,10).frame(height:28).background(obLilac,in:Capsule())
            }
            Button { model.act(.cancel) } label:{ Image(systemName:"xmark") }.help(tr("Закрити","Close"))
        }.font(.system(size:14,weight:.medium)).buttonStyle(.plain)
            .foregroundStyle(.white).padding(.horizontal,12).frame(height:42)
            .background(.black.opacity(0.94),in:Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.22)))
            .environment(\.colorScheme,.dark)
    }
}

struct StudioCustomSize:View {
    @State var width:String
    @State var height:String
    let maximum:CGSize
    let use:(StudioSizing?)->Void
    @FocusState private var focused:Bool
    var body:some View {
        let w = Int(width) ?? 0,h = Int(height) ?? 0
        let valid = w >= 3 && h >= 3 && CGFloat(w) <= maximum.width && CGFloat(h) <= maximum.height
        VStack(alignment:.leading,spacing:12) {
            Text(tr("Розмір у пікселях","Size in pixels","Размер в пикселях")).font(.headline)
            HStack {
                TextField("W",text:$width).focused($focused)
                Text("×").foregroundStyle(.secondary)
                TextField("H",text:$height)
            }.textFieldStyle(.roundedBorder).onSubmit { if valid { use(.init(width:w,height:h)) } }
            Text(tr("Доступно","Available","Доступно")+"  \(Int(maximum.width)) × \(Int(maximum.height))")
                .foregroundStyle(valid ? Color.secondary:.orange).monospacedDigit().font(.callout)
            HStack {
                Button(tr("Скасувати","Cancel")) { use(nil) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Готово","Done")) { use(.init(width:w,height:h)) }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(18).frame(width:285,height:176).background(.black.opacity(0.96),in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.white.opacity(0.24)))
            .environment(\.colorScheme,.dark).onAppear { focused = true }
    }
}
