import SwiftUI
import UniformTypeIdentifiers
import AppKit

enum StudioSection:Int,CaseIterable,Identifiable {
    case capture,keys,editor,files,recorder,advanced,cloud
    var id:Int { rawValue }
    var title:String {
        switch self {
        case .capture:tr("Знімок","Capture","Снимок")
        case .keys:tr("Клавіші","Keys","Клавиши")
        case .editor:tr("Редактор","Editor","Редактор")
        case .files:tr("Файли","Files","Файлы")
        case .recorder:tr("Запис","Record","Запись")
        case .advanced:tr("Ще","More","Ещё")
        case .cloud:tr("Хмара","Cloud","Облако")
        }
    }
}

struct ShotSettings:SettingsPart {
    @ObservedObject var hub:Hub
    @ObservedObject var shots:Shots
    var body:some View {
        StudioSettings(hub:hub,shots:shots,center:hub.studio)
    }
}

struct StudioSettings:SettingsPart {
    @ObservedObject var hub:Hub
    @ObservedObject var shots:Shots
    @ObservedObject var center:StudioCenter
    @StateObject var listener = KeyListener()
    @State var section = StudioSection.capture
    @State var message:String?
    @State var focused:StudioCommand?
    @State var more = false
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            header
            Picker("",selection:$section) {
                ForEach(StudioSection.allCases) { page in Text(page.title).tag(page) }
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
            if let message {
                HStack {
                    Text(message).font(.callout)
                    Spacer()
                    Button { self.message = nil } label:{ Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(11).background(settingsAccent.opacity(0.1),in:.rect(cornerRadius:10))
            }
            switch section {
            case .capture:capture
            case .keys:commands
            case .editor:editor
            case .files:files
            case .recorder:recording
            case .advanced:advanced
            case .cloud:CloudPreferences(desk:center.cloud)
            }
        }
        .onAppear { shots.look() }
        .onChange(of:center.revealCloud,initial:true) { _,requested in
            if requested { section = .cloud;center.revealCloud = false }
        }
        .onChange(of:section) { _,_ in listener.stop();message = nil }
        .onDisappear { listener.stop() }
    }
    private var header:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:10) {
                Image(systemName:"rectangle.stack.fill").symbolRenderingMode(.hierarchical)
                    .foregroundStyle(settingsAccent).font(.system(size:18,weight:.medium))
                Text("Notchly Studio").font(.system(size:16,weight:.semibold))
                Spacer(minLength:6)
                Button { center.choose() } label:{ Label(tr("Відкрити…","Open…","Открыть…"),systemImage:"folder") }
                Button { center.show() } label:{ Label(tr("Історія","History"),systemImage:"clock.arrow.circlepath") }
            }
            if section == .capture {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:7) { tiles }.frame(minWidth:625)
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:7) { tiles }
                }
                HStack {
                    Text(tr("Перетягни команди, щоб змінити порядок у меню й Студії.",
                            "Drag to reorder these commands in the menu and Studio.",
                            "Перетащи команды, чтобы изменить порядок в меню и Студии."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button(tr("Скинути","Reset")) { center.options.commands = StudioCommand.capture }
                        .buttonStyle(.link).disabled(center.options.commands == StudioCommand.capture)
                }
            }
        }
    }
    @ViewBuilder private var tiles:some View {
        ForEach(center.options.commands) { item in
            StudioShortcutCard(command:item,perform:start)
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(focused == item ? settingsAccent:.clear,lineWidth:2))
                .draggable("studio.command."+item.rawValue)
                .dropDestination(for:String.self) { strings,_ in
                    guard let string = strings.first,string.hasPrefix("studio.command."),
                          let command = StudioCommand(rawValue:String(string.dropFirst("studio.command.".count))),
                          let from = center.options.commands.firstIndex(of:command),
                          let to = center.options.commands.firstIndex(of:item) else { return false }
                    reorder(from,to);return true
                } isTargeted:{ inside in
                    if inside { focused = item } else if focused == item { focused = nil }
                }
                .contextMenu {
                    if let i = center.options.commands.firstIndex(of:item) {
                        Button(tr("Ліворуч","Move left","Влево")) { reorder(i,i-1) }.disabled(i == 0)
                        Button(tr("Праворуч","Move right","Вправо")) { reorder(i,i+1) }.disabled(i+1 == center.options.commands.count)
                    }
                }
        }
    }
    /// The window of the settings would lie in the middle of the picture.
    func start(_ command:StudioCommand) {
        NSApp.keyWindow?.close()
        center.perform(command)
    }
    private func reorder(_ from:Int,_ to:Int) {
        var next = center.options.commands
        guard next.indices.contains(from),next.indices.contains(to) else { return }
        next.insert(next.remove(at:from),at:to)
        withAnimation(hub.options.behavior.animations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ?
                      .spring(response:0.25,dampingFraction:0.86):nil) { center.options.commands = next }
    }

    func flag(_ key:String,_ fallback:Bool = false) -> Binding<Bool> {
        .init(get:{ center.options.flag(key,fallback) },set:{ center.options.setFlag(key,$0) })
    }
    func value(_ key:String,_ fallback:String = "") -> Binding<String> {
        .init(get:{ center.options.options[key] ?? fallback },set:{ center.options.options[key] = String($0.prefix(220)) })
    }
    func number(_ key:String,_ fallback:Double,_ limits:ClosedRange<Double>) -> Binding<Double> {
        .init(get:{ center.options.number(key,fallback,limits) },set:{ center.options.options[key] = String($0) })
    }
    func choice(_ key:String,_ fallback:String,_ choices:[(String,String)]) -> some View {
        Picker("",selection:value(key,fallback)) {
            ForEach(choices,id:\.0) { option in Text(option.1).tag(option.0) }
        }.labelsHidden().fixedSize()
    }
    func percent(_ amount:Binding<Double>,_ limits:ClosedRange<Double> = 0...1) -> some View {
        HStack {
            Slider(value:amount.steps(of:0.01),in:limits).frame(width:132)
            Text("\(Int((amount.wrappedValue*100).rounded()))%").monospacedDigit().frame(width:42,alignment:.trailing)
        }
    }
    @ViewBuilder private var capture:some View {
        if !shots.allowed {
            group {
                row(tr("Запис екрана","Screen Recording"),tr("Для наявних файлів цей дозвіл не потрібен.",
                    "Existing files can be edited without this permission.","Уже сохранённые файлы можно редактировать без доступа к экрану.")) {
                    Button(tr("Перевірити ще раз","Check again")) { shots.look() }
                    Button(tr("Дозволити…","Allow…"),action:shots.ask)
                }
            }
        }
        group {
            row(tr("Затримка","Delay","Задержка"),tr("Esc скасовує відлік.","Press Esc to cancel.","Esc отменяет отсчёт.")) {
                Picker("",selection:$center.options.delay) {
                    ForEach([0,3,5,10,30],id:\.self) { n in
                        Text(n == 0 ? tr("Одразу","Now","Сразу"):"\(n) "+tr("с","s","с")).tag(n)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:275)
            }
            divider
            toggle(tr("Підтвердити область","Confirm selection","Подтверждать область"),flag("confirm"),
                   tr("Уточни межі перед знімком. Enter підтверджує, A вирівнює.","Adjust the edges first. Return confirms and A snaps the edges.",
                      "Можно подвинуть границы. Enter подтверждает, A выравнивает по краям."))
            divider
            row(tr("Прив’язка","Target","Привязка"),tr("Tab змінює режим","Tab cycles modes","Tab меняет режим")) {
                choice("target","0",StudioSelectMode.allCases.map { (String($0.rawValue),$0.label) })
            }
            divider
            toggle(tr("До контрастних меж","Snap to contrast","К контрастным границам"),flag("snap"),
                   tr("Утримуй ⌥ для точного вибору.","Hold ⌥ to bypass snapping.","Удерживай ⌥ для точного выбора."))
            divider
            row(tr("Затемнення","Dimming","Затемнение")) { percent(number("dim",0.42,0...0.92),0...0.92) }
            divider
            DisclosureGroup(isExpanded:$more) {
                toggle(tr("Покажи курсор на знімку","Include pointer","Показывать курсор на снимке"),flag("cursor"))
                toggle(tr("Сховати значки стільниці","Hide desktop icons","Скрывать значки рабочего стола"),flag("noDesktop"))
                toggle(tr("Сховати Dock Notchly","Hide Notchly’s Dock","Скрывать Dock Notchly"),flag("noDock"))
                toggle(tr("Лупа","Magnifier","Лупа"),flag("loupe",true))
                toggle(tr("Сітка","Grid","Сетка"),flag("crosshair"))
                toggle(tr("Панель команд","Command bar","Панель команд"),flag("guide",true))
            } label: { GroupLabel(text:tr("Курсор, лупа й напрямні","Pointer, magnifier and guides","Курсор, лупа и направляющие"),isOpen:$more) }
            .padding(.vertical,13)
        }
        heading(tr("Після знімка","Afterwards"))
        group {
            toggle(tr("Редагувати після захоплення","Edit after capture","Редактировать после захвата"),$hub.options.shots.draws)
            if hub.options.shots.draws {
                divider
                row(tr("Редактор","Editor","Редактор")) {
                    Picker("",selection:$center.options.captureEditor) {
                        Text(tr("Студія","Studio","Студия")).tag(true)
                        Text(tr("На весь екран","Full screen","Во весь экран")).tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:228)
                }
                if center.options.captureEditor {
                    divider
                    toggle(tr("Розмітка на місці виділення","Annotate in place","Разметка на месте выделения"),flag("region.inline",true))
                    if center.options.flag("region.inline",true) && !center.options.closeOnCopy {
                        divider
                        toggle(tr("Закривати виділення після копіювання","Dismiss selection after copying","Закрывать выделение после копирования"),flag("region.close",true))
                    }
                }
            }
            divider
            toggle(tr("Копіювати в буфер","Copy to the clipboard"),$hub.options.shots.copies).disabled(!hub.options.shots.saves)
            divider
            toggle(tr("Зберігати файл","Save a file"),$hub.options.shots.saves).disabled(!hub.options.shots.copies)
            divider
            row(StudioCommand.quick.title) {
                choice("quick.action","both",[("both",tr("Зберегти й скопіювати","Save and copy","Сохранить и скопировать")),
                    ("copy",tr("Скопіювати","Copy")),("save",tr("Зберегти","Save")),
                    ("path",tr("Файл і шлях","Save and copy path","Сохранить и скопировать путь")),
                    ("none",tr("Лише відкрити","Open only","Только открыть"))])
            }
            divider
            toggle(tr("Відкрити швидкий знімок у Студії","Open quick captures in Studio","Открывать быстрые снимки в Студии"),flag("quick.edit"))
            divider
            row(StudioCommand.recognition.title) {
                Picker("",selection:$center.options.text) {
                    ForEach(StudioTextResult.allCases,id:\.self) { option in Text(option.title).tag(option) }
                }.labelsHidden().fixedSize()
            }
            divider
            toggle(tr("Швидке розпізнавання","Fast recognition","Быстрое распознавание"),$center.options.fast)
        }
        thumbnails
        scrolling
    }
    @ViewBuilder private var commands:some View {
        group {
            toggle(tr("Глобальні клавіші Студії","Global Studio shortcuts","Глобальные сочетания Studio"),flag("shortcuts",true),
                   tr("При вимкненні всі призначення залишаться. Команди доступні в меню й у Dock.",
                      "Turn off shortcuts without losing your assignments. Commands remain in the menu and Dock.",
                      "Сочетания сохранятся. Команды останутся в меню и Dock."))
        }
        group {
            ForEach(StudioCommand.allCases) { command in
                if command != .region { divider }
                let taken = center.options.shortcutsEnabled && (center.refused.contains(command) || hub.combo(command).belongsToSystem)
                row(command.title,taken ? tr("Цю комбінацію вже займає macOS або інша програма.","macOS or another app already uses these keys."):nil) {
                    KeyRecorder(combo:.init(get:{ hub.combo(command) },set:{ hub.assign($0,to:command) }),
                                name:command.binding,listener:listener)
                }
            }
        }
        Button(tr("Типові комбінації","Restore default shortcuts","Вернуть стандартные сочетания")) {
            let defaults = PanelOptions.Shots()
            hub.options.shots.area = defaults.area;hub.options.shots.screen = defaults.screen;hub.options.shots.words = defaults.words
            center.options.bindings = StudioOptions().bindings
        }
    }
}
