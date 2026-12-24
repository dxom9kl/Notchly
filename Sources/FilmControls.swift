import SwiftUI
import AppKit
import Combine

@MainActor
final class FilmControls:ObservableObject {
    enum Phase:Equatable {
        case setup,consent,delay(Int),opening,live,paused,finishing,rendering
        enum Stop { case close,cancelStart,finish,ignore }
        var stop:Stop {
            switch self {
            case .setup: .close
            case .consent,.delay,.opening: .cancelStart
            case .live,.paused: .finish
            case .finishing,.rendering: .ignore
            }
        }
    }
    @Published var options:FilmSession
    @Published var phase:Phase = .setup
    @Published var elapsed = 0.0
    @Published var dropped = 0
    @Published var fraction = 0.0
    @Published var warning:String?
    @Published var canMinimize = false
    func shortcut(key:UInt16,flags:NSEvent.ModifierFlags,secure:Bool,repeatKey:Bool) -> String? {
        guard phase == .live,options.shortcuts else { return nil }
        return FilmSession.shortcut(key:key,flags:flags,secure:secure,repeatKey:repeatKey)
    }
    @Published var microphones = [FilmDeviceChoice]()
    @Published var cameras = [FilmDeviceChoice]()
    var start:()->Void = {}
    var cancel:()->Void = {}
    var stop:()->Void = {}
    var pause:()->Void = {}
    var hide:()->Void = {}
    var discover:(Bool)->Void = { _ in }
    var devicesLoaded = Set<Bool>()
    init(_ session:FilmSession) {
        options = session
        if !session.plan.valid,let size = session.availableSizes.first { options.plan.size = size }
    }
    var live:Bool { phase == .live || phase == .paused }
    var canCancel:Bool {
        switch phase {
        case .setup,.delay,.consent,.opening,.rendering:true
        default:false
        }
    }
    var activity:String {
        switch phase {
        case .setup:return tr("Параметри запису","Recording options","Настройки записи")
        case .consent:return tr("Доступ до пристроїв","Device access","Доступ к устройствам")
        case .delay:return tr("До початку запису","Recording starts in","До начала записи")
        case .opening:return tr("Підготовка","Preparing","Подготовка")
        case .live:return tr("Запис","Recording","Запись")
        case .paused:return tr("Пауза","Paused","Пауза")
        case .finishing:return tr("Завершення","Finishing","Завершение")
        case .rendering:return tr("Експорт","Export","Экспорт")+"  \(Int(fraction*100))%"
        }
    }
}

struct FilmDeviceChoice:Identifiable,Equatable {
    let id:String
    let name:String
}

struct FilmGlass:ViewModifier {
    var radius:CGFloat
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        content.background {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(Color(red:0.062,green:0.065,blue:0.083).opacity(0.85)))
                .overlay(shape.fill(LinearGradient(colors:[.white.opacity(0.085),.clear],startPoint:.topLeading,endPoint:.bottom)))
                .overlay(shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.34),.white.opacity(0.09),.white.opacity(0.16)],
                                                          startPoint:.top,endPoint:.bottom),lineWidth:0.9))
        }.environment(\.colorScheme,.dark)
    }
}

struct FilmPreparation:View {
    @ObservedObject var panel:FilmControls
    static let size = CGSize(width:416,height:400)
    private let tint = Color(red:0.52,green:0.68,blue:1)
    private let red = Color(red:1,green:0.31,blue:0.36)
    var body:some View {
        VStack(spacing:14) {
            HStack(spacing:11) {
                ZStack {
                    Circle().fill(red.opacity(0.14))
                    Image(systemName:"record.circle").font(.system(size:21,weight:.semibold)).foregroundStyle(red)
                }.frame(width:38,height:38)
                VStack(alignment:.leading,spacing:2) {
                    Text(tr("Запис екрана","Screen recording","Запись экрана")).font(.system(size:16.5,weight:.semibold))
                    Text(panel.options.format.rawValue.uppercased()+"  ·  "+dimensions(panel.options.plan.size))
                        .font(.system(size:11,weight:.medium)).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button(action:panel.cancel) {
                    Image(systemName:"xmark").font(.system(size:11,weight:.bold)).frame(width:25,height:25)
                        .background(.white.opacity(0.085),in:Circle())
                }.buttonStyle(.plain).help(tr("Скасувати","Cancel"))
            }
            HStack(spacing:7) {
                Menu {
                    ForEach(panel.options.availableSizes.indices,id:\.self) { i in
                        let s = panel.options.availableSizes[i]
                        Button { panel.options.plan.size = s } label:{
                            if panel.options.plan.size == s { Label(dimensions(s),systemImage:"checkmark") }
                            else { Text(dimensions(s)) }
                        }
                    }
                } label:{ choice("viewfinder",dimensions(panel.options.plan.size)) }
                Menu {
                    Picker("",selection:$panel.options.plan.fps) {
                        ForEach(FilmSession.rates,id:\.self) { Text("\($0) fps").tag($0) }
                    }.labelsHidden()
                } label:{ choice("speedometer","\(panel.options.plan.fps) fps") }
                Menu {
                    Picker("",selection:$panel.options.count) {
                        ForEach(FilmSession.delays,id:\.self) { n in Text("\(n) "+tr("с","s","с")).tag(n) }
                    }.labelsHidden()
                } label:{ choice("timer","\(panel.options.count) "+tr("с","s","с")) }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:7) {
                source("speaker.wave.2.fill",tr("Система","System","Система"),$panel.options.plan.system)
                    .disabled(panel.options.format == .gif)
                source("mic.fill",tr("Мікрофон","Mic","Микрофон"),$panel.options.plan.microphone)
                    .disabled(panel.options.format == .gif)
                source("video.fill",tr("Камера","Camera","Камера"),$panel.options.plan.camera)
                Menu {
                    device(false)
                    device(true)
                    Divider()
                    Toggle(tr("Рамка й таймер","Frame and timer","Рамка и таймер"),isOn:$panel.options.hud)
                    Toggle(tr("Коло","Circle","Круг"),isOn:$panel.options.round)
                    Menu(tr("Кут","Corner","Угол")) {
                        Picker("",selection:$panel.options.corner) {
                            ForEach(FilmSession.corners,id:\.self) { dir in
                                Text(["tl":"↖","tr":"↗","bl":"↙","br":"↘"][dir] ?? "").tag(dir)
                            }
                        }.labelsHidden()
                    }
                    Menu(tr("Розмір камери","Camera size","Размер камеры")) {
                        ForEach([80,120,165,220,320,400,480],id:\.self) { size in
                            Button("\(size) pt") { panel.options.cameraEdge = CGFloat(size) }
                        }
                    }
                    if panel.options.plan.microphone && panel.options.plan.system {
                        Divider()
                        Toggle(tr("Звести звук","Mix audio tracks","Свести звук"),isOn:$panel.options.mix)
                    }
                } label:{
                    Image(systemName:"slider.horizontal.3").font(.system(size:15,weight:.medium)).frame(width:37,height:62)
                        .background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
                }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help(panel.activity)
            }
            VStack(spacing:7) {
                row(tr("Вказівник","Pointer","Указатель"),"cursorarrow",$panel.options.pointer)
                row(tr("Підсвічувати клацання","Highlight clicks","Подсвечивать щелчки"),"cursorarrow.click.2",$panel.options.clicks)
                row(tr("Комбінації ⌘ / ⌃","⌘ / ⌃ shortcuts","Сочетания ⌘ / ⌃"),"keyboard",$panel.options.shortcuts)
                    .help(tr("Лише команди з ⌘ або ⌃. Текст не збирається.",
                             "Command and Control shortcuts only. Typed text is never collected.",
                             "Только команды с ⌘ или ⌃. Вводимый текст не записывается."))
            }
            Divider()
            HStack {
                Text(tr("Після запису","When finished","После записи"))
                Spacer()
                Picker("",selection:$panel.options.after) {
                    ForEach(FilmAfter.allCases,id:\.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(maxWidth:225)
            }
            Button(action:panel.start) {
                HStack(spacing:8) {
                    Circle().fill(.white).frame(width:11,height:11)
                    Text(tr("Почати запис","Start recording","Начать запись")).font(.system(size:13.5,weight:.semibold))
                }.frame(maxWidth:.infinity).frame(height:39)
                    .background(LinearGradient(colors:[red,Color(red:0.89,green:0.17,blue:0.27)],startPoint:.top,endPoint:.bottom),
                                in:RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.24)))
            }.disabled(!panel.options.plan.valid).buttonStyle(.plain)
        }
        .foregroundStyle(.white).font(.system(size:12.5,weight:.medium))
        .padding(.horizontal,19).frame(maxWidth:.infinity,maxHeight:.infinity)
        .modifier(FilmGlass(radius:23)).tint(tint)
        .onChange(of:panel.options.plan.microphone,initial:true) { _,on in if on { panel.discover(false) } }
        .onChange(of:panel.options.plan.camera,initial:true) { _,on in if on { panel.discover(true) } }
    }
    private func dimensions(_ s:CGSize) -> String { "\(Int(s.width)) × \(Int(s.height))" }
    private func choice(_ icon:String,_ title:String) -> some View {
        HStack(spacing:5) {
            Image(systemName:icon).foregroundStyle(.secondary)
            Text(title).monospacedDigit()
            Image(systemName:"chevron.down").font(.system(size:8,weight:.bold)).foregroundStyle(.secondary)
        }.font(.system(size:11.6,weight:.medium)).lineLimit(1).frame(maxWidth:.infinity).frame(height:33)
            .background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
    }
    private func row(_ label:String,_ symbol:String,_ binding:Binding<Bool>) -> some View {
        HStack(spacing:9) {
            Image(systemName:symbol).foregroundStyle(.secondary).frame(width:18)
            Text(label)
            Spacer()
            Toggle(label,isOn:binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(height:21)
    }
    private func source(_ icon:String,_ label:String,_ selected:Binding<Bool>) -> some View {
        let on = selected.wrappedValue
        return Button { selected.wrappedValue.toggle() } label:{
            VStack(spacing:6) {
                Image(systemName:icon).font(.system(size:17,weight:.medium)).frame(height:20)
                Text(label).font(.system(size:11.3,weight:.medium)).lineLimit(1)
            }.frame(maxWidth:.infinity).frame(height:62)
                .foregroundStyle(on ? tint:.white.opacity(0.68))
                .background(on ? tint.opacity(0.16):.white.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(on ? tint.opacity(0.38):.white.opacity(0.04)))
        }.buttonStyle(.plain).accessibilityValue(on ? tr("Увімкнено","On","Включено"):tr("Вимкнено","Off","Выключено"))
    }
    @ViewBuilder private func device(_ camera:Bool) -> some View {
        let choices = camera ? panel.cameras:panel.microphones
        if camera ? panel.options.plan.camera:panel.options.plan.microphone {
            let name = camera ? tr("Камера","Camera","Камера"):tr("Мікрофон","Microphone","Микрофон")
            Menu(name) {
                Picker(name,selection:camera ? $panel.options.plan.cameraID:$panel.options.plan.micID) {
                    Text(tr("Системний вибір","System default","Как в системе")).tag(String?.none)
                    ForEach(choices) { item in Text(item.name).tag(Optional(item.id)) }
                }.labelsHidden()
            }
        }
    }
}

struct FilmTransportHUD:View {
    @ObservedObject var panel:FilmControls
    static let size = CGSize(width:246,height:52)
    private let red = Color(red:1,green:0.31,blue:0.36)
    var body:some View {
        HStack(spacing:12) {
            if panel.live {
                let paused = panel.phase == .paused
                HStack(spacing:7) {
                    if let warning = panel.warning {
                        Image(systemName:"mic.slash.fill").foregroundStyle(.orange)
                            .accessibilityLabel(warning).help(warning)
                    } else {
                        Circle().fill(paused ? .orange:red).frame(width:8,height:8)
                    }
                    Text(FilmSession.clock(panel.elapsed)).font(.system(size:14.5,weight:.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                }.help(panel.dropped>0 ? "\(panel.dropped) "+tr("пропущено","dropped frames","пропущено кадров"):panel.activity)
                Spacer(minLength:0)
                action(paused ? "play.fill":"pause.fill",
                       paused ? tr("Продовжити","Resume","Продолжить"):tr("Пауза","Pause","Пауза"),panel.pause)
                action("stop.fill",tr("Зупинити","Stop","Остановить"),panel.stop,true)
                action("chevron.down",tr("Згорнути","Minimize","Свернуть"),panel.hide)
                    .disabled(!panel.canMinimize).opacity(panel.canMinimize ? 1:0.38)
            } else {
                if case .delay(let n) = panel.phase {
                    ZStack {
                        Circle().stroke(.white.opacity(0.14),lineWidth:2)
                        Circle().trim(from:0,to:CGFloat(n)/CGFloat(max(1,panel.options.count)))
                            .stroke(red,style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(-90))
                        Text("\(n)").monospacedDigit().bold()
                    }.frame(width:29,height:29)
                } else { ProgressView().controlSize(.small) }
                Text(panel.activity).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:0)
                if panel.canCancel { action("xmark",tr("Скасувати","Cancel"),panel.cancel) }
            }
        }.font(.system(size:12.5,weight:.medium)).foregroundStyle(.white)
            .padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity)
            .modifier(FilmGlass(radius:26))
    }
    private func action(_ icon:String,_ title:String,_ click:@escaping ()->Void,_ stop:Bool = false) -> some View {
        Button(action:click) {
            Image(systemName:icon).font(.system(size:12,weight:.semibold))
                .frame(width:30,height:30).background(stop ? red:.white.opacity(0.09),in:Circle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}
