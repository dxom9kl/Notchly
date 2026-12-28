import SwiftUI
import AppKit

struct WindowSettings: SettingsPart {
    @ObservedObject var store: DockStore
    var motionPage = false
    var input:InputSafety? = nil
    private var preferences: WindowPreferences { .init(store.options.preferences) }
    @State private var ax = AXIsProcessTrusted()
    @State private var access = CGPreflightScreenCaptureAccess()

    var body: some View {
        if motionPage {
            DockMotionChoices(store:store)
            previews
            transitions
        } else { switcher }
    }
    @ViewBuilder private var switcher:some View {
        group {
            row(tr("Перемикач вікон","Window switcher"),
                tr("Натисни коротко, щоб повернутись, або утримуй клавішу для вибору. Shift змінює напрямок.",
                   "Tap to go back. Hold the modifier to browse and release to switch. Shift reverses direction.")) {
                Button(tr("Спробувати","Try it"),action:store.toggleWindows)
                Toggle("",isOn:store.flagBinding("windows.switcher")).labelsHidden().controlSize(.small)
            }
            if preferences.enabled {
                divider
                row(tr("Сполучення клавіш","Shortcut")) {
                    Picker("",selection:store.flagBinding("windows.command")) {
                        Text("⌥ Tab").tag(false)
                        Text("⌘ Tab").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if preferences.command {
                    if let input { InputSafetySettings(input:input) }
                    Text(tr("Для заміни ⌘Tab потрібен Універсальний доступ. Щоб повернути системне сполучення, вибери ⌥Tab.",
                            "Replacing ⌘Tab needs Accessibility. Select ⌥Tab to return ⌘Tab to macOS.",
                            "Для замены ⌘Tab нужен универсальный доступ. Выбери ⌥Tab, чтобы вернуть ⌘Tab системе."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(.bottom,7)
                    if !ax {
                        Button(tr("Налаштувати доступ","Set up access","Настроить доступ")) { store.displaySettings(.access) }
                    }
                }
                divider
                toggle(tr("Вікна активної програми","Current app windows"),store.flagBinding("windows.same"),
                       tr("⌥ та клавіша над Tab. В українській розкладці нею пишуть [ і ].","Option and the key above Tab. Ukrainian and Russian layouts type [ and ] with it.",
                          "⌥ и клавиша над Tab. В украинской и русской раскладках ею печатают [ и ]."))
            }
            divider
            toggle(tr("Змінювати простір Dock","Switch Dock workspaces"),store.flagBinding("windows.workspaces"),"⌃ ⌥ ←   ·   ⌃ ⌥ →")
            if !store.shortcutsFailed.isEmpty {
                let keys = store.shortcutsFailed.sorted().joined(separator:"   ")
                Text(tr("macOS не надала ці клавіші. Вибери інше сполучення або закрий інший перемикач.",
                        "macOS did not release these keys. Choose another shortcut or quit the other switcher.")+"  "+keys)
                    .foregroundStyle(.orange).font(.callout).padding(.vertical,10)
            }
        }
        heading(tr("Подання","Layout"))
        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:10) {
            ForEach(WindowPresentation.allCases,id:\.self) { mode in
                Button {
                    store.options.preferences["windows.style"] = mode.rawValue
                } label: { WindowModeSample(mode:mode,selected:mode == preferences.presentation) }
                .buttonStyle(DockPressStyle())
            }
        }
        Text(tr("Стрілки пересувають вибір, ↩ відкриває, Esc скасовує. W закриває вікно, M згортає, Q завершує програму. У списку додай Shift до команд. Вводь назву або вибери номер 1–9.",
                "Arrows select, Return opens, Esc cancels. W closes, M minimizes, Q quits. In List, hold Shift for commands. Type to filter or press 1–9 to open."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        filters
    }
    @ViewBuilder private var previews: some View {
        heading(tr("Попередній перегляд","Previews"))
        group {
            toggle(tr("Вікна при наведенні на програму","Show windows on hover"),store.flagBinding("windows.hover",true))
            if store.options.flag("windows.hover",true) {
                divider
                row(tr("Затримка","Delay")) {
                    Slider(value:$store.options.hoverDelay.steps(of:0.05),in:0.05...2).frame(width:163)
                    Text(String(format:"%.2f s",store.options.hoverDelay)).monospacedDigit()
                }
            }
            divider
            toggle(tr("Мініатюри вікон","Window thumbnails"),store.flagBinding("windows.thumbnails"),
                   tr("За замовчуванням видно лише значки та назви. Знімки вікон залишаються в пам’яті до закриття.",
                      "Icons and titles are shown by default. Thumbnails stay in memory only until the panel closes."))
            if preferences.thumbnails && !access {
                divider
                row(tr("Запис екрана","Screen Recording"),tr("Потрібно для мініатюр.","Required for thumbnails.")) {
                    Button(tr("Дозволити…","Allow…")) {
                        if CGRequestScreenCaptureAccess() { access = true }
                        else if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            if !ax {
                divider
                row(tr("Універсальний доступ","Accessibility"),
                    tr("Без дозволу можна перейти до програми. Для окремих вікон та їх кнопок надай доступ.",
                       "Without access you can switch apps. Grant access to raise, close or minimize individual windows.")) {
                    Button(tr("Як надати доступ","Set up access")) { store.displaySettings(.access) }
                }
            }
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            ax = AXIsProcessTrusted(); access = CGPreflightScreenCaptureAccess()
        }
    }
    @ViewBuilder private var filters: some View {
        heading(tr("Які вікна показувати","Which windows to include"))
        group {
            toggle(tr("Лише поточний робочий стіл","Current Space only"),store.flagBinding("windows.space"))
            divider; toggle(tr("Лише поточний дисплей","Current display only"),store.flagBinding("windows.display"))
            divider; toggle(tr("Згорнуті вікна","Minimized windows"),store.flagBinding("windows.minimized",true))
            divider; toggle(tr("Приховані програми","Hidden apps"),store.flagBinding("windows.hidden",true))
            divider; toggle(tr("Програми без вікон","Apps without windows"),store.flagBinding("windows.apps",true))
            divider; toggle(tr("За назвою програми","Sort by app name"),store.flagBinding("windows.alpha"),
                            tr("Інакше за останнім використанням.","Otherwise sorted by recent use."))
        }
    }
    @ViewBuilder private var transitions: some View {
        heading(tr("Рух і виділення","Motion and focus"))
        group {
            row(tr("Поява","Entrance")) {
                Picker("",selection:store.textBinding("windows.motion","rise")) {
                    Text(tr("Проявлення","Fade")).tag("fade")
                    Text(tr("Підйом","Rise")).tag("rise")
                    Text(tr("Фокус","Focus")).tag("focus")
                    Text(tr("Одразу","Instant")).tag("instant")
                }.labelsHidden().fixedSize()
            }
            divider
            row(tr("Вибір","Selection")) {
                Picker("",selection:store.textBinding("windows.emphasis","border")) {
                    Text(tr("Рамка","Border")).tag("border")
                    Text(tr("Масштаб","Scale")).tag("scale")
                    Text(tr("Сяйво","Glow")).tag("glow")
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            divider; toggle(tr("Виліт до панелі","Fly to Dock on selection"),store.flagBinding("windows.fly",true))
        }
        heading(tr("Згортання","Minimize"))
        if store.options.nativeMinimize {
            group {
                row("macOS",tr("Системна анімація для жовтої кнопки й ⌘M.",
                               "Native animation for the yellow button and ⌘M.",
                               "Системная анимация для жёлтой кнопки и ⌘M.")) {
                    Button(SettingsPage.dock.title) { store.displaySettings(.dock) }
                }
            }
        } else {
            WindowFlightChoices(selection:store.textBinding("windows.minimize","system"),edge:store.options.edge)
            Text(tr("Застосовується до мініатюр у Notchly. Якщо мініатюра недоступна, діє системний ефект.",
                    "For windows minimized from a Notchly preview. macOS handles the transition when no preview is available."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct WindowFlightChoices:View {
    @Binding var selection:String
    let edge:DockEdge
    @State private var hover:WindowMinimize?
    @Environment(\.accessibilityReduceMotion) private var still

    private func title(_ mode:WindowMinimize) -> String {
        switch mode {
        case .system: return "macOS"
        case .genie: return tr("Джин","Genie")
        case .softGenie: return tr("М’який джин","Soft genie")
        case .funnel: return tr("Лійка","Funnel")
        case .scale: return tr("Масштаб","Scale")
        }
    }

    var body:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:7),count:5),spacing:7) {
            ForEach(WindowMinimize.allCases,id:\.self) { mode in
                let selected = mode.rawValue == selection
                Button { selection = mode.rawValue } label: {
                    DockChoice(label:title(mode),selected:selected,hovered:hover == mode,height:83,inset:6) {
                        WindowFlightSample(mode:mode,edge:edge,inside:hover == mode && !still)
                    }
                }.buttonStyle(DockPressStyle())
                 .accessibilityAddTraits(selected ? .isSelected:[])
                 .onHover { over in
                     if over { hover = mode } else if hover == mode { hover = nil }
                 }
            }
        }
    }
}

/// No capture in Settings. All five cards share a single drawing and exercise
/// the same geometry as a real minimize or restore.
private struct WindowFlightSample:View {
    let mode:WindowMinimize
    let edge:DockEdge
    let inside:Bool
    @State private var phase:CGFloat?
    @MainActor private static let sample:NSImage? = {
        let shape = RoundedRectangle(cornerRadius:12,style:.continuous)
        let content = VStack(spacing:0) {
            HStack(spacing:5) {
                ForEach([Color.red,.yellow,.green],id:\.self) { $0.frame(width:7,height:7).clipShape(Circle()) }
                Spacer()
            }.padding(.horizontal,9).frame(height:21).background(Color(dock:0x393944))
            LinearGradient(colors:[Color(dock:0x8887ff),Color(dock:0x5141ae),Color(dock:0xfb8a78)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
                .overlay(Image(systemName:"mountain.2.fill").font(.system(size:44)).foregroundStyle(.white.opacity(0.87)))
        }.frame(width:184,height:124).clipShape(shape).overlay(shape.strokeBorder(.white.opacity(0.28),lineWidth:2))
        let renderer = ImageRenderer(content:content)
        renderer.scale = 2
        return renderer.nsImage
    }()
    var body:some View {
        GeometryReader { proxy in
            let box = CGRect(origin:.zero,size:proxy.size)
            let vertical = edge.vertical, left = edge == .left
            let size = max(18,min(vertical ? box.width-25:box.width-12,vertical ? 87:81))
            let rect = CGRect(x:(box.width-size)/2+(vertical ? (left ? 9:-9):0),
                              y:(box.height-size*0.674)/2+(vertical ? 0:9),width:size,height:size*0.674)
            let rail = CGRect(x:vertical ? (left ? 4:box.width-17):box.midX-33,
                              y:vertical ? box.midY-33:4,width:vertical ? 13:66,height:vertical ? 66:13)
            let dest = CGRect(x:vertical ? rail.midX-5:rail.maxX-14,y:vertical ? rail.minY+4:rail.midY-5,width:10,height:10)
            ZStack {
                Color(dock:0x1b1b23)
                Capsule().fill(.white.opacity(0.12)).frame(width:rail.width,height:rail.height)
                    .position(x:rail.midX,y:box.height-rail.midY)
                ForEach(0..<5,id:\.self) { index in
                    RoundedRectangle(cornerRadius:2.5,style:.continuous)
                        .fill(index == 4 ? Color(dock:0xaf99ff):.white.opacity(0.34))
                        .frame(width:8.5,height:8.5).position(
                            x:vertical ? rail.midX:rail.minX+9+CGFloat(index)*12,
                            y:vertical ? box.height-rail.maxY+9+CGFloat(index)*12:box.height-rail.midY)
                }
                if mode == .system {
                    Image(systemName:"macwindow").font(.system(size:32,weight:.light)).foregroundStyle(.white.opacity(0.92))
                        .position(x:rect.midX,y:box.height-rect.midY)
                } else if let image = Self.sample {
                    WindowFlight(image:image,from:rect,to:dest,area:box,mode:mode,edge:edge,progress:phase ?? 0.32)
                }
            }
        }
        .task(id:inside) {
            guard mode != .system else { return }
            guard inside else { phase = nil;return }
            phase = 0
            do { try await Task.sleep(for:.milliseconds(95)) } catch { return }
            withAnimation(.timingCurve(0.3,0.08,0.31,1,duration:0.44)) { phase = 1 }
            do { try await Task.sleep(for:.milliseconds(564)) } catch { return }
            withAnimation(.easeOut(duration:0.38)) { phase = 0 }
        }
    }
}

private struct WindowModeSample: View {
    let mode:WindowPresentation
    let selected:Bool
    @State private var inside = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var summary:String {
        switch mode {
        case .grid: tr("Усі вікна, по три в ряд.","A gallery of windows, three per row.","Все окна по три в ряд.")
        case .ribbon: tr("Вибране вікно в центрі стрічки.","The selected window stays in the center.","Выбранное окно в центре ленты.")
        case .stage: tr("Велике вікно, програми під ним.","One large preview with apps below.","Крупное окно и значки под ним.")
        case .dock: tr("З’являється біля значка програми.","Opens from the app icon in the Dock.","Раскрывается из значка в Dock.")
        case .fan: tr("Стос вікон з одного краю до іншого.","Leaf through overlapping windows.","Листай окна, разложенные веером.")
        case .list: tr("Пошук за назвою та клавіші 1–9.","Search by name and choose with 1–9.","Поиск по названию и выбор цифрами 1–9.")
        }
    }

    var body:some View {
        DockChoice(label:mode.label,selected:selected,hovered:inside,subtitle:summary,height:108,space:4) {
            WindowSketch(mode:mode,progress:inside && !still ? 1:0)
                .background(Color(dock:0x19181e)).clipped()
        }
        .accessibilityAddTraits(selected ? .isSelected:[])
        .onHover { yes in withAnimation(still ? nil:.spring(response:0.43,dampingFraction:0.78)) { inside = yes } }
    }
}

struct WindowSketch: View, Animatable {
    let mode:WindowPresentation
    var progress:CGFloat
    var animatableData:CGFloat { get { progress } set { progress = newValue } }
    private let colors:[UInt32] = [0x4978cc,0xf17a6b,0x9c75df,0x42aaa4,0xe99b56,0x786bc4]

    var body:some View {
        Canvas { c,s in draw(&c,s) }
    }
    private func draw(_ c:inout GraphicsContext,_ s:CGSize) {
        let scale = min(s.height/108,s.width/224)
        guard scale > 0 else { return }
        c.translateBy(x:s.width/2,y:s.height/2)
        c.scaleBy(x:scale,y:scale)
        let t = progress
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> Path {
            Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:r)
        }
        func tile(_ index:Int,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ current:Bool,_ angle:Double = 0) {
            var g = c
            let tint = Color(dock:colors[index%6])
            g.translateBy(x:x,y:y)
            g.rotate(by:.degrees(angle))
            g.translateBy(x:-w*0.5,y:-h*0.5)
            let mask = box(0,0,w,h,4.5)
            if current { g.stroke(box(-2.5,-2.5,w+5,h+5,7),with:.color(.white.opacity(0.97)),lineWidth:1.45) }
            g.fill(mask,with:.linearGradient(.init(colors:[tint,tint.opacity(0.68)]),
                                            startPoint:.zero,endPoint:.init(x:w,y:h)))
            g.clip(to:mask)
            g.fill(box(0,0,w,h*0.22,0),with:.color(.black.opacity(0.29)))
            for i in 0..<3 {
                let light = [0xff735e,0xffcf55,0x60d18b] as [UInt32]
                g.fill(box(4+3.5*CGFloat(i),h*0.10-1,2.5,2.5,1.3),with:.color(Color(dock:light[i])))
            }
            g.fill(box(0,h*0.22,w*0.24,h,0),with:.color(.black.opacity(0.16)))
            for i in 0..<3 {
                let line = w*[0.57,0.47,0.36][i]
                g.fill(box(w*0.32,h*(0.36+CGFloat(i)*0.175),line,max(1.6,h*0.098),1.5),with:.color(.white.opacity(i == 0 ? 0.49:0.25)))
            }
        }
        func apps(_ y:CGFloat,_ focus:Int) {
            c.fill(box(-62,y-9,124,18,6),with:.color(.white.opacity(0.09)))
            for i in 0..<6 {
                let rise:CGFloat = i == focus ? 2:0
                c.fill(box(CGFloat(i)*19-53.5-rise,y-6-rise*1.5,12+rise*2,12+rise*2,3),with:.color(Color(dock:colors[i])))
            }
        }
        switch mode {
        case .grid:
            for i in 0..<6 {
                tile(i,CGFloat(i%3-1)*62,CGFloat(i/3)*44-22,50,32,i == (t > 0.5 ? 4:1))
            }
        case .ribbon:
            for i in 0...3 {
                let d = CGFloat(i-1)-t, scale = max(0.64,1-abs(d)*0.28)
                tile(i,d*82,0,82*scale,57*scale,abs(d)<0.5)
            }
        case .stage:
            tile(t > 0.5 ? 3:1,0,-11,96+4*t,58,true)
            apps(37,t > 0.5 ? 3:1)
        case .dock:
            let anchor = 19*t-9
            c.fill(box(anchor-58,-37,116,68,10),with:.color(.white.opacity(0.11)))
            for i in [0,2,1] { tile(i+1,anchor+CGFloat(i-1)*35,-9,i == 1 ? 48:28,i == 1 ? 36:25,i == 1) }
            apps(36,t > 0.5 ? 3:2)
        case .fan:
            for i in [0,4,1,3,2] {
                let d = CGFloat(i-2)
                tile(i,d*(29+5*t),abs(d)*7-4,73,52,i == 2,Double(d)*(10+2*t))
            }
        case .list:
            c.fill(box(-76,-41,152,82,9),with:.color(.white.opacity(0.08)))
            c.fill(box(-71,-18+18*t,142,18,5),with:.color(.white.opacity(0.17)))
            for i in 0...3 {
                let y = CGFloat(i)*18-27
                c.fill(box(-64,y-5,10,10,3),with:.color(Color(dock:colors[i])))
                c.fill(box(-47,y-2,CGFloat(43+(i*13)%39),4,2),with:.color(.white.opacity(0.5)))
                c.fill(box(56,y-3,7,6,2),with:.color(.white.opacity(0.34)))
            }
        }
    }
}
