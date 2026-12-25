import SwiftUI
import AppKit

struct StudioProperties:View {
    @ObservedObject var doc:StudioDocument
    @State private var fillColor = false
    @State private var stamps = false
    private var tool:StudioTool { doc.current }
    private func edit<T>(_ key:WritableKeyPath<StudioStyle,T>) -> Binding<T> {
        Binding(get:{doc.style[keyPath:key]},set:{doc.updateStyle(key,$0)})
    }
    private var line:some View { Color.primary.opacity(0.15).frame(width:1,height:15).padding(.horizontal,2) }
    private func option(_ key:WritableKeyPath<StudioStyle,Bool>,_ symbol:String,_ title:String) -> some View {
        let flag = doc.style[keyPath:key]
        return StudioButton(symbol:symbol,title:title,chosen:flag,edge:27,size:13) { doc.updateStyle(key,!flag) }
    }
    private func slider(_ key:WritableKeyPath<StudioStyle,CGFloat>,_ range:ClosedRange<CGFloat>,_ symbol:String,_ title:String,
                        suffix:String = "",multiplier:CGFloat = 1) -> some View {
        let value = doc.style[keyPath:key]
        return HStack(spacing:5) {
            Image(systemName:symbol).font(.system(size:12))
            Slider(value:Binding(get:{value},set:{doc.updateStyle(key,$0,group:String(describing:key))}),
                   in:range,onEditingChanged:{ active in if !active { doc.end() } })
                .controlSize(.small).frame(width:77).accessibilityLabel(title)
            Text((key == \StudioStyle.zoom ? String(format:"%.1f",value):"\(Int((value*multiplier).rounded()))")+suffix)
                .monospacedDigit().frame(width:34,alignment:.leading)
        }.padding(.horizontal,4).help(title)
    }
    var body:some View {
        HStack(spacing:3) {
            switch tool {
            case .select:selection
            case .crop:crop
            case .text:text
            case .number:number
            case .stamp:emoji
            case .redact:redact
            case .lens:lens
            case .eyedropper:
                Text(tr("Натисни, щоб вибрати колір. Правий клік копіює HEX.",
                        "Click to pick a color. Right-click to copy HEX.",
                        "Нажми, чтобы выбрать цвет. Правый клик копирует HEX.")).padding(.horizontal,7)
            default:drawing
            }
            if ![.select,.crop,.eyedropper,.redact,.stamp].contains(tool) {
                line
                slider(\.opacity,0.02...1,"circle.lefthalf.filled",tr("Непрозорість","Opacity","Непрозрачность"),suffix:"%",multiplier:100)
                if tool != .spotlight && tool != .marker {
                    option(\.shadow,"square.on.square.dashed",tr("Тінь","Shadow","Тень"))
                }
            }
        }.font(.system(size:11.5,weight:.medium)).frame(height:28)
            .padding(.horizontal,5)
    }
    @ViewBuilder private var selection:some View {
        if doc.selection.isEmpty {
            Text(tr("Shift для кількох шарів. ⌥ і перетягни для копії.",
                    "Shift-click to select multiple layers. Option-drag to duplicate.",
                    "Shift для выбора нескольких слоёв. Зажми ⌥ и перетащи, чтобы дублировать."))
        } else {
            Text("\(doc.selection.count) " + tr("вибрано","selected","выбрано"))
            line
            StudioButton(symbol:"plus.square.on.square",title:tr("Дублювати","Duplicate"),edge:27) { doc.duplicate() }
            StudioButton(symbol:"trash",title:tr("Видалити","Delete"),edge:27) { doc.delete() }
        }
        line
        transforms
    }
    private var transforms:some View {
        HStack(spacing:2) {
            StudioButton(symbol:"rotate.left",title:tr("Проти годинникової","Rotate left","Повернуть влево"),edge:27) { doc.rotate(-1) }
            StudioButton(symbol:"rotate.right",title:tr("За годинниковою","Rotate right","Повернуть вправо"),edge:27) { doc.rotate(1) }
            StudioButton(symbol:"arrow.left.and.right.righttriangle.left.righttriangle.right",title:tr("Відбити по горизонталі","Flip horizontal","Отразить по горизонтали"),
                         chosen:doc.page.flipX,edge:27) { doc.mutate { $0.flipX.toggle() } }
            StudioButton(symbol:"arrow.up.and.down.righttriangle.up.righttriangle.down",title:tr("Відбити по вертикалі","Flip vertical","Отразить по вертикали"),
                         chosen:doc.page.flipY,edge:27) { doc.mutate { $0.flipY.toggle() } }
        }
    }
    private var crop:some View {
        HStack(spacing:5) {
            Picker("",selection:$doc.aspect) {
                Text(tr("Довільно","Free","Свободно")).tag(nil as CGFloat?)
                ForEach(Array([CGSize(width:1,height:1),CGSize(width:4,height:3),CGSize(width:3,height:2),
                         CGSize(width:16,height:9),CGSize(width:9,height:16),CGSize(width:4,height:5)].enumerated()),id:\.offset) { _,dim in
                    Text("\(Int(dim.width))∶\(Int(dim.height))").tag(Optional(dim.width/dim.height))
                }
            }.labelsHidden().frame(width:110).controlSize(.small)
            Toggle(tr("За межами","Extend canvas","Расширить холст"),isOn:$doc.extend).controlSize(.small)
            line
            transforms
            StudioButton(symbol:"arrow.counterclockwise",title:tr("Весь кадр","Restore crop","Весь кадр"),edge:27) {
                doc.mutate { $0.crop = doc.canvas.image.studioBounds };doc.resetView()
            }
        }
    }
    @ViewBuilder private var drawing:some View {
        if tool != .image {
            slider(\.width,0.5...(tool == .marker ? 120:48),"lineweight",tr("Товщина","Width","Толщина"))
        }
        if [.pen,.marker].contains(tool) {
            option(\.smooth,"scribble.variable",tr("Згладити","Smooth","Сгладить"))
            option(\.pressure,"hand.draw",tr("Натиск пера","Pen pressure","Нажим пера"))
            if tool == .marker {
                StudioButton(symbol:"text.line.first.and.arrowtriangle.forward",title:tr("Підсвічувати рядки","Snap to lines of text","Выделять строки текста"),
                             chosen:doc.smartMarker,edge:27) {
                    doc.smartMarker.toggle()
                    doc.recognizeLines(doc.smartMarker)
                }
            }
        }
        if [.rectangle,.oval,.line,.arrow,.ruler].contains(tool) {
            Picker("",selection:edit(\.line)) {
                Text("━━").tag(StudioLine.solid);Text("┅┅").tag(StudioLine.dash);Text("•••").tag(StudioLine.dots)
            }.pickerStyle(.segmented).labelsHidden().frame(width:115).controlSize(.small)
        }
        if tool == .rectangle || tool == .oval {
            line
            Picker("",selection:edit(\.fill)) {
                Image(systemName:"square").tag(StudioFill.stroke)
                Image(systemName:"square.inset.filled").tag(StudioFill.both)
                Image(systemName:"square.fill").tag(StudioFill.fill)
            }.pickerStyle(.segmented).labelsHidden().frame(width:98).controlSize(.small)
            if doc.style.fill == .both { fill }
        }
        if [.image,.rectangle,.spotlight].contains(tool) {
            slider(\.corner,0...120,"rectangle.roundedtop",tr("Кути","Corners","Углы"))
        }
        if tool == .ruler {
            option(\.pointsUnit,"ruler","pt / px")
            Text(doc.style.pointsUnit ? "pt":"px")
            Text(tr("1 по вертикалі, 2 по горизонталі","1 vertical, 2 horizontal","1 по вертикали, 2 по горизонтали")).foregroundStyle(.secondary)
        }
        if tool == .arrow {
            Picker("",selection:edit(\.tip)) {
                ForEach(StudioTip.allCases,id:\.self) { style in
                    Text(arrowName(style)).tag(style)
                }
            }.labelsHidden().frame(width:135).controlSize(.small)
        }
        if tool.linear && doc.single != nil {
            StudioButton(symbol:"arrow.left.arrow.right",title:tr("Розвернути","Reverse","Развернуть"),edge:27) { doc.reverseLine() }
        }
    }
    private func arrowName(_ style:StudioTip) -> String {
        switch style {
        case .point: tr("Звичайна","Point","Обычная")
        case .both: tr("Двостороння","Double","Двусторонняя")
        case .broad: tr("Широка","Wide","Широкая")
        case .open: tr("Відкрита","Open tip","Открытая")
        case .circle: tr("З колом","Round tail","С кружком")
        case .sketch: tr("Ескіз","Sketch","Эскиз")
        }
    }
    private var fill:some View {
        Button { fillColor.toggle() } label:{
            Circle().fill(StudioInk.rgb(doc.style.fillColor)).frame(width:17,height:17)
        }.buttonStyle(.plain).popover(isPresented:$fillColor) { StudioColorPanel(doc:doc,fill:true) }
    }
    private var text:some View {
        HStack(spacing:2) {
            Menu {
                Button(tr("Системний","System","Системный")) { doc.updateStyle(\.font,"") }
                ForEach(NSFontManager.shared.availableFontFamilies.sorted(),id:\.self) { family in
                    Button(family) { doc.updateStyle(\.font,family) }
                }
            } label:{ Text(doc.style.font.isEmpty ? "SF Pro":doc.style.font).lineLimit(1) }
                .menuStyle(.borderlessButton).frame(width:93)
            slider(\.fontSize,8...164,"textformat.size",tr("Розмір","Size"))
            option(\.bold,"bold",tr("Жирний","Bold","Жирный"))
            option(\.italic,"italic",tr("Курсив","Italic","Курсив"))
            option(\.underline,"underline",tr("Підкреслений","Underline","Подчёркивание"))
            option(\.strike,"strikethrough",tr("Закреслений","Strike","Зачёркивание"))
            line
            Picker("",selection:edit(\.alignment)) {
                ForEach(StudioAlignment.allCases,id:\.self) { a in
                    Image(systemName:"text.align"+a.rawValue).tag(a)
                }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width:100)
            option(\.textFill,"character.square.fill",tr("Фон тексту","Text background","Фон текста"))
            option(\.textStroke,"character",tr("Контур","Outline","Контур"))
            if doc.style.textFill { fill }
            if let layer = doc.single {
                StudioButton(symbol:"pencil",title:tr("Змінити","Edit"),edge:27) { doc.onText(layer.id) }
            }
        }
    }
    private var number:some View {
        let value = doc.single?.number ?? doc.countFrom ?? doc.page.nextNumber
        return HStack(spacing:6) {
            Stepper("\(value)",value:Binding(get:{value},set:doc.setNumber),in:1...3999).fixedSize().controlSize(.mini)
            Picker("",selection:edit(\.count)) {
                ForEach(StudioCount.allCases,id:\.self) { style in Text(style.label(1)).tag(style) }
            }.labelsHidden().pickerStyle(.segmented).frame(width:149).controlSize(.small)
            option(\.pointer,"location.north.fill",tr("Вказівник","Pointer","Указатель"))
            slider(\.fontSize,8...133,"textformat.size",tr("Розмір","Size"))
        }
    }
    private var redact:some View {
        HStack(spacing:7) {
            Picker("",selection:edit(\.cover)) {
                ForEach(StudioCover.allCases,id:\.self) { cover in Text(cover.title).tag(cover) }
            }.labelsHidden().pickerStyle(.segmented).frame(width:380).controlSize(.small)
            if [.blur,.pixels].contains(doc.style.cover) {
                slider(\.strength,2...125,"square.grid.3x3.fill",tr("Сила","Strength","Сила"))
                Text(tr("Для секретів вибери суцільний колір","Use opaque for secrets","Для личных данных выбери заливку"))
                    .foregroundStyle(.yellow)
            }
        }
    }
    @ViewBuilder private var lens:some View {
        slider(\.zoom,1.1...6,"plus.magnifyingglass",tr("Наближення","Magnification","Увеличение"),suffix:"×")
        slider(\.width,0.5...20,"circle",tr("Контур","Border","Обводка"))
        if let layer = doc.single {
            let value = layer.box.width/doc.page.scale
            Slider(value:Binding(get:{min(320,max(40,value))},set:{ size in
                let d = size*doc.page.scale
                doc.modify(layer.id,group:"lens") {
                    $0.box = CGRect(x:layer.center.x-d/2,y:layer.center.y-d/2,width:d,height:d)
                }
            }),in:40...320,onEditingChanged:{ if !$0 { doc.end() } }).controlSize(.small).frame(width:87)
            Text("\(Int(value)) pt").font(.caption)
        }
    }
    private var emoji:some View {
        HStack(spacing:3) {
            ForEach(Array("👍👎👉✅❌⚠️🔥✨🚀🥳❤️👀💡🎯🐹".map(String.init)),id:\.self) { icon in
                Button { setStamp(icon) } label:{
                    Text(icon).font(.system(size:17)).frame(width:25,height:27)
                        .background(StudioInk.blue.opacity(doc.stamp == icon ? 0.45:0),in:.rect(cornerRadius:5))
                }.buttonStyle(.plain)
            }
            StudioButton(symbol:"face.smiling",title:tr("Ще емодзі","More emoji","Ещё эмодзи"),edge:27) { stamps.toggle() }
                .popover(isPresented:$stamps) { StudioStamps(select:setStamp) }
            StudioButton(symbol:"photo.badge.plus",title:StudioAction.addImage.title,edge:27) { doc.command(.addImage) }
            line
            slider(\.fontSize,16...256,"textformat.size",tr("Розмір","Size"))
        }
    }
    private func setStamp(_ icon:String) {
        doc.stamp = icon
        if let item = doc.single { doc.modify(item.id) { $0.text = icon } }
        stamps = false
    }
}

private struct StudioStamps:View {
    var select:(String)->Void
    @State private var input = ""
    private let sets = ["😀😅🤣😂🥲🥹🙂😉😎🤔🤯🤓🤩🥳😇🤭😅🤨😠😵‍💫🥰🤔😱🤫😶‍🌫️",
                        "✅❌⛔️☑️❓❗️⚠️🔒🔓🚧📌⚡️💥🔍🎯🏆🧩⏰❤️💛💚🩵💜🖤🤍",
                        "🐹🐱🐶🐭🐼🐰🦊🌵🌲🌸🌞🌙⭐️🌧️🌈❄️☀️🍀🍏🍋🍕🎉🎁🎈🚀"]
    @State private var tab = 0
    var body:some View {
        VStack(spacing:14) {
            Picker("",selection:$tab) {
                Text("🙂").tag(0);Text("✅").tag(1);Text("🐹").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(36)),count:5),spacing:10) {
                ForEach(Array(sets[tab].enumerated()),id:\.offset) { _,icon in
                    Button { select(String(icon)) } label: { Text(String(icon)).font(.title2) }.buttonStyle(.plain)
                }
            }
            HStack {
                TextField(tr("Свій штамп","Custom stamp","Свой штамп"),text:$input)
                Button(tr("Додати","Add")) { select(String(input.prefix(12))) }.disabled(input.isEmpty)
            }
        }.frame(width:224).padding(15)
    }
}
