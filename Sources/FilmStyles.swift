import SwiftUI
import AppKit

extension FilmInspector {
    func ease(_ binding:Binding<FilmEase>) -> some View {
        Picker(tr("Перехід","Transition","Переход"),selection:binding) {
            Text(tr("М’який","Gentle","Мягкий")).tag(FilmEase.gentle)
            Text(tr("Плавний","Smooth","Плавный")).tag(FilmEase.smooth)
            Text(tr("Швидкий","Dynamic","Быстрый")).tag(FilmEase.dynamic)
        }
    }
    @ViewBuilder func textControls(_ item:FilmBlock) -> some View {
        TextField(tr("Текст","Text"),text:doc.block(item,\.content),axis:.vertical)
            .textFieldStyle(.plain).lineLimit(2...7).padding(9)
            .background(.white.opacity(0.079),in:RoundedRectangle(cornerRadius:8))
        Picker("",selection:doc.block(item,\.font)) {
            Text(tr("Системний шрифт","System font","Системный шрифт")).tag("")
            ForEach(NSFontManager.shared.availableFontFamilies.sorted(),id:\.self) { family in
                Text(family).tag(family)
            }
        }.labelsHidden()
        HStack(spacing:3) {
            FilmButton(icon:"bold",label:tr("Жирний","Bold"),selected:item.bold) { doc.modify(item.id) { $0.bold.toggle() } }
            FilmButton(icon:"italic",label:tr("Курсив","Italic"),selected:item.italic) { doc.modify(item.id) { $0.italic.toggle() } }
            FilmButton(icon:"character.textbox",label:tr("Обведення","Outline","Обводка"),selected:item.edge) {
                doc.modify(item.id) { $0.edge.toggle() }
            }
            Spacer()
            ForEach(0...2,id:\.self) { i in
                FilmButton(icon:["text.alignleft","text.aligncenter","text.alignright"][i],
                           label:tr("Вирівняти","Align","Выровнять"),selected:item.align == i) {
                    doc.modify(item.id) { $0.align = i }
                }
            }
        }
        bar(tr("Розмір","Size","Размер"),doc.block(item,\.size),0.005...0.35)
        rgb(tr("Текст","Text"),doc.block(item,\.color))
        Picker("",selection:doc.block(item,\.matte)) {
            Text(tr("Без фону","None","Без фона")).tag(FilmMatte.none)
            Text(tr("Блок","Box","Блок")).tag(FilmMatte.box)
            Text(tr("Капсула","Pill","Капсула")).tag(FilmMatte.pill)
        }.labelsHidden().pickerStyle(.segmented)
        if item.matte != .none { rgb(tr("Тло","Background","Фон"),doc.block(item,\.background)) }
        if item.effect == .caption {
            Button(tr("Стиль для всіх субтитрів","Style all captions","Стиль для всех субтитров")) {
                doc.alter { value in
                    for i in value.blocks.indices where value.blocks[i].effect == .caption {
                        let previous = value.blocks[i]
                        var next = item
                        next.id = previous.id;next.content = previous.content
                        next.start = previous.start;next.end = previous.end
                        value.blocks[i] = next
                    }
                }
            }
        }
    }
    @ViewBuilder var look:some View {
        let style = doc.edit.style
        let frame = style.frame
        Picker("",selection:doc.style(\.frame.kind)) {
            ForEach(StudioFrame.Kind.allCases,id:\.self) { item in Text(item.title).tag(item) }
        }.labelsHidden().pickerStyle(.segmented)
        head(tr("Тло","Background","Фон"))
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:6),spacing:5) {
            ForEach(0..<48,id:\.self) { index in
                let selected = frame.kind != .plain && style.wallpaper == nil && style.backdrop == nil && frame.background == index
                Button {
                    doc.alter {
                        if $0.style.frame.kind == .plain { $0.style.frame.kind = .card }
                        $0.style.frame.background = index;$0.style.wallpaper = nil;$0.style.backdrop = nil
                    }
                } label:{
                    if let image = StudioPaint.swatch(index,mini:true) {
                        Image(decorative:image,scale:1).resizable().aspectRatio(contentMode:.fill)
                            .frame(width:31,height:25).clipShape(RoundedRectangle(cornerRadius:6))
                            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.white.opacity(selected ? 1:0.15),lineWidth:selected ? 2:0.6))
                    }
                }.buttonStyle(.plain).accessibilityLabel("\(index+1)")
            }
        }
        HStack {
            Button(tr("Зображення","Image","Картинка")) { doc.wallpaper() }
            Button(tr("Шпалери","Wallpaper","Обои")) { doc.wallpaper(desk:true) }
            Spacer()
            ColorPicker(tr("Колір","Color","Цвет"),selection:Binding(get:{
                StudioInk.rgb(style.backdrop ?? 0x282a35)
            },set:{ value in
                doc.alter("solid") {
                    if $0.style.frame.kind == .plain { $0.style.frame.kind = .card }
                    $0.style.backdrop = StudioInk.hex(value);$0.style.wallpaper = nil
                }
            }),supportsOpacity:false).labelsHidden()
        }
        if frame.kind != .plain {
            Divider()
            bar(tr("Поля","Padding","Поля"),doc.style(\.frame.padding),0...0.5)
            bar(tr("Кути","Corners","Углы"),doc.style(\.frame.radius),0...0.4)
            bar(tr("Тінь","Shadow","Тень"),doc.style(\.frame.shadow),0...1)
            bar(tr("Обведення","Outline","Обводка"),doc.style(\.frame.border),0...16,suffix:" px",scale:1)
            if style.wallpaper != nil { bar(tr("Розмиття","Blur","Размытие"),doc.style(\.frame.blur),0...100,suffix:"",scale:1) }
            if frame.kind == .window { toggle(tr("Темне вікно","Dark window","Тёмное окно"),\.frame.dark) }
        }
    }

    @ViewBuilder var cursor:some View {
        if doc.signals.points.isEmpty {
            hint(tr("Для цієї доріжки запиши екран з вказівником у Notchly.",
                    "Record with the pointer enabled in Notchly to add this track.",
                    "Для этой дорожки запиши экран в Notchly с включённым указателем."))
        } else {
            Picker("",selection:doc.style(\.cursor)) {
                Image(systemName:"eye.slash").tag(FilmPointer.hidden)
                Image(systemName:"cursorarrow").tag(FilmPointer.arrow)
                Image(systemName:"circle.fill").tag(FilmPointer.spot)
                Image(systemName:"circle").tag(FilmPointer.ring)
            }.labelsHidden().pickerStyle(.segmented)
            bar(tr("Розмір","Size","Размер"),doc.style(\.size),0.2...4)
            bar(tr("Згладжування","Smoothing","Сглаживание"),doc.style(\.smooth),0...1)
            toggle(tr("Слід руху","Motion trail","След движения"),\.trail)
            toggle(tr("Нахил у русі","Tilt on movement","Наклон при движении"),\.tilt)
            toggle(tr("Ховати під час простою","Hide when idle","Скрывать при простое"),\.idle)
            toggle(tr("Ховати під час команд","Hide during shortcuts","Скрывать при командах"),\.typing)
            toggle(tr("Повернути на початок GIF","Return for GIF loop","Вернуть к началу GIF"),\.loop)
            Divider()
            head(tr("Натискання","Clicks","Нажатия"))
            Picker("",selection:doc.style(\.click)) {
                Text(tr("Немає","None","Нет")).tag(FilmClick.none)
                Text(tr("Хвиля","Ripple","Волна")).tag(FilmClick.ripple)
                Text(tr("Ореол","Halo","Ореол")).tag(FilmClick.halo)
            }.labelsHidden().pickerStyle(.segmented)
            rgb(tr("Колір","Color","Цвет"),doc.style(\.accent))
            if doc.signals.points.contains(where:\.pressed) {
                Divider()
                FilmAutomaticZoom(doc:doc)
            }
        }
        if !doc.signals.labels.isEmpty {
            Divider()
            toggle(tr("Комбінації клавіш","Shortcuts","Сочетания клавиш"),\.keys)
            toggle(tr("Зверху","At the top","Сверху"),\.keyTop)
            toggle(tr("Темна підказка","Dark labels","Тёмные подсказки"),\.keyboardDark)
        }
    }
    @ViewBuilder var camera:some View {
        if doc.original.camera != nil {
            toggle(FilmPane.camera.title,\.camera)
            if doc.edit.style.camera {
                Picker("",selection:doc.style(\.face)) {
                    Image(systemName:"circle").tag(FilmFace.circle)
                    Image(systemName:"square").tag(FilmFace.square)
                    Image(systemName:"rectangle").tag(FilmFace.wide)
                    Image(systemName:"rectangle.portrait").tag(FilmFace.portrait)
                }.labelsHidden().pickerStyle(.segmented)
                toggle(tr("Віддзеркалення","Mirror","Отразить"),\.mirror)
                toggle(tr("Зменшувати під час зуму","Shrink on zoom","Уменьшать при приближении"),\.shrink)
                let last = doc.signals.camera(doc.transport.time)
                let value = Binding<CGFloat>(get:{
                    let s = doc.edit.style
                    return s.cameraPos == nil ? last?.size ?? s.cameraSize:s.cameraSize
                },set:{ next in
                    doc.alter("size") {
                        if $0.style.cameraPos == nil { $0.style.cameraPos = last?.center ?? .init(x:0.84,y:0.8) }
                        $0.style.cameraSize = next
                    }
                })
                bar(tr("Розмір","Size","Размер"),value,0.02...1)
                hint(tr("Перетягни камеру на кадрі.","Drag the camera on the frame.","Перетаскивай камеру прямо на кадре."))
                Button(tr("Відновити рух камери","Restore recorded movement","Вернуть движение камеры")) {
                    doc.alter { $0.style.cameraPos = nil }
                }
            }
        } else {
            hint(tr("Окремої доріжки камери немає.","No camera track for this clip.","У этого ролика нет отдельной дорожки камеры."))
        }
    }
    @ViewBuilder var sound:some View {
        if doc.source.sounds == 0 {
            hint(tr("Запис без звуку.","This clip is silent.","В этом ролике нет звука."))
        } else {
            ForEach(0..<doc.source.sounds,id:\.self) { i in
                let binding = Binding<Double>(get:{
                    let levels = doc.edit.style.volumes
                    return levels.indices.contains(i) ? levels[i]:1.0
                },set:{ next in
                    doc.alter("volume\(i)") {
                        while $0.style.volumes.count<=i { $0.style.volumes.append(1) }
                        $0.style.volumes[i] = next
                    }
                })
                bar(tr("Доріжка","Track","Дорожка")+" \(i+1)",binding,0...1)
            }
            if doc.source.sounds>1 {
                toggle(tr("Звести в одну доріжку","Mix to one track","Свести в одну дорожку"),\.mix)
            }
            if doc.profile.format == .gif { hint(tr("GIF без звуку.","GIF has no sound.","GIF не содержит звук.")) }
        }
    }
}

private struct FilmAutomaticZoom:View {
    @ObservedObject var doc:FilmDocument
    @State private var intensity:Double = 2.2
    @State private var curve = FilmEase.smooth
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(tr("Автоматичний зум","Auto zoom","Автоприближение"))
                Spacer();Text(String(format:"%.1f×",intensity)).monospacedDigit()
            }
            Slider(value:$intensity.steps(of:0.1),in:1.2...5)
            Picker("",selection:$curve) {
                Text(tr("М’який","Gentle","Мягкий")).tag(FilmEase.gentle)
                Text(tr("Плавний","Smooth","Плавный")).tag(FilmEase.smooth)
                Text(tr("Швидкий","Dynamic","Быстрый")).tag(FilmEase.dynamic)
            }.labelsHidden().pickerStyle(.segmented)
            HStack {
                Button(tr("За клацаннями","From clicks","По нажатиям")) {
                    doc.alter { $0.zooms(for:doc.signals,amount:intensity,curve:curve) }
                }
                Button(tr("Очистити","Clear","Очистить")) {
                    doc.alter { $0.blocks.removeAll { $0.effect == .zoom && $0.automatic } }
                }
            }
        }
    }
}
