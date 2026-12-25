import SwiftUI

struct FilmInspector:View {
    @ObservedObject var doc:FilmDocument
    let pane:FilmPane
    @Environment(\.studioSkin) var skin
    var title:String {
        if doc.cropping { return tr("Обрізати","Crop") }
        return pane == .clip ? doc.focus?.effect.title ?? pane.title:pane.title
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Image(systemName:doc.cropping ? "crop":pane == .clip ? (doc.focus?.effect.symbol ?? pane.icon):pane.icon)
                    .foregroundStyle(.secondary)
                Text(title).font(.system(size:14,weight:.semibold))
                Spacer()
                FilmButton(icon:"xmark",label:tr("Закрити","Close","Закрыть"),width:23,height:23,filled:true) { doc.choose(pane) }
            }.padding(.horizontal,14).frame(height:45)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    switch pane {
                    case .clip:
                        if doc.cropping { cropTool }
                        else if let item = doc.focus { options(item) }
                        else { clipTool }
                    case .look:look
                    case .pointer:cursor
                    case .camera:camera
                    case .audio:sound
                    case .captions:subtitles
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,15).padding(.vertical,14)
                    .disabled(doc.busy).controlSize(.small)
            }
        }.font(.system(size:12.2,weight:.medium))
    }
    func head(_ title:String) -> some View {
        Text(title).font(.system(size:11.4,weight:.semibold)).foregroundStyle(.secondary)
    }
    func hint(_ title:String) -> some View {
        Text(title).font(.system(size:11.4)).foregroundStyle(.secondary)
            .lineSpacing(2).fixedSize(horizontal:false,vertical:true)
    }
    func toggle(_ title:String,_ key:WritableKeyPath<FilmStyle,Bool>) -> some View {
        Toggle(isOn:doc.style(key)) { Text(title).frame(maxWidth:.infinity,alignment:.leading) }
            .toggleStyle(.switch).controlSize(.mini)
    }
    func rgb(_ label:String,_ binding:Binding<UInt32>) -> some View {
        HStack {
            Text(label)
            Spacer()
            ColorPicker(label,selection:Binding(get:{ StudioInk.rgb(binding.wrappedValue) },
                                               set:{ binding.wrappedValue = StudioInk.hex($0) }),supportsOpacity:false)
                .labelsHidden()
        }
    }
    func bar<N:BinaryFloatingPoint>(_ title:String,_ binding:Binding<N>,_ range:ClosedRange<N>,suffix:String = "%",scale:Double = 100) -> some View where N.Stride:BinaryFloatingPoint {
        VStack(spacing:2) {
            HStack {
                Text(title)
                Spacer()
                let value = Double(binding.wrappedValue)*scale
                Text(String(format:scale == 1 && abs(value)<10 ? "%.2f":"%.0f",value)+suffix)
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value:binding,in:range)
        }
    }
    @ViewBuilder private var clipTool:some View {
        HStack {
            Text(doc.filename).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(tr("Показати","Show")) { doc.reveal() }
        }
        Text("\(Int(doc.source.size.width)) × \(Int(doc.source.size.height))   ·   \(doc.source.rateLabel(doc.source.suggestedRate))")
            .monospacedDigit().foregroundStyle(.secondary)
        Divider()
        head(tr("Межі","In and out","Границы"))
        HStack {
            Button(tr("Початок","Start","Начало")+"  I") { doc.clip(start:true,time:doc.transport.time) }
            Button(tr("Кінець","End","Конец")+"  O") { doc.clip(start:false,time:doc.transport.time) }
            Button(tr("Скинути","Reset")) { doc.alter { $0.start = 0;$0.end = doc.duration } }
        }
        Divider()
        head(tr("Додати","Add"))
        ForEach(FilmEffect.allCases) { effect in
            Button { doc.add(effect) } label:{
                HStack(spacing:9) {
                    Image(systemName:effect.symbol).foregroundStyle(StudioInk.rgb(effect.color)).frame(width:20)
                    Text(effect.title)
                    Spacer()
                    Image(systemName:"plus").font(.caption).foregroundStyle(.tertiary)
                }.frame(height:18).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    @ViewBuilder private var cropTool:some View {
        head(tr("Пропорції","Aspect ratio","Пропорции"))
        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:8) {
            ForEach(["16:9","9:16","1:1","3:2","4:3","4:5"],id:\.self) { code in
                Button {
                    let numbers = code.split(separator:":").compactMap { Double($0) }
                    if numbers.count == 2 { doc.fit(numbers[0]/numbers[1]) }
                } label:{ Text(code).frame(maxWidth:.infinity) }
            }
        }
        let size = doc.edit.crop.using(doc.source.size)
        Text("\(Int(size.width)) × \(Int(size.height)) px").monospacedDigit().foregroundStyle(.secondary)
        Button(tr("Скинути","Reset")) { doc.fit(nil) }
        Divider()
        Button { doc.cropMode(false) } label:{ Text(tr("Готово","Done")).frame(maxWidth:.infinity) }
            .buttonStyle(.borderedProminent).controlSize(.large)
    }

    @ViewBuilder private func options(_ item:FilmBlock) -> some View {
        HStack {
            head(FilmSession.clock(item.start,precise:true)+"  —  "+FilmSession.clock(item.end,precise:true))
            Spacer()
            FilmButton(icon:"plus.square.on.square",label:tr("Дублювати","Duplicate","Дублировать"),width:22) { doc.duplicate(item) }
            FilmButton(icon:"trash",label:tr("Видалити","Delete"),tone:.red,width:22) { doc.remove(item.id) }
        }
        Divider()
        switch item.effect {
        case .cut:
            hint(tr("Заштриховану частину буде вирізано.","The striped section will be cut.","Заштрихованный участок будет вырезан."))
        case .hold:
            bar(item.effect.title,doc.block(item,\.value),0.1...30,suffix:tr(" с"," s"," с"),scale:1)
            presets(item,[0.25,0.5,1,2,3,5])
        case .rate:
            bar(item.effect.title,doc.block(item,\.value),0.25...10,suffix:"×",scale:1)
            presets(item,[0.25,0.5,0.75,1,2,3,5,10])
        case .zoom:
            bar(item.effect.title,doc.block(item,\.value),1.2...5,suffix:"×",scale:1)
            Toggle(tr("Стежити за вказівником","Follow pointer","Следить за указателем"),isOn:doc.block(item,\.follow))
                .disabled(doc.signals.points.isEmpty)
            if !item.follow { hint(tr("Клацни на кадрі, щоб вибрати центр.","Click the frame to set the center.","Нажми на кадр, чтобы выбрать центр.")) }
            ease(doc.block(item,\.easing))
            Button(tr("Застосувати до всіх наближень","Apply to all zooms","Применить ко всем приближениям")) {
                doc.alter { edit in
                    for i in edit.blocks.indices where edit.blocks[i].effect == .zoom {
                        edit.blocks[i].value = item.value;edit.blocks[i].easing = item.easing;edit.blocks[i].fade = item.fade
                    }
                }
            }
        case .title,.caption:textControls(item)
        case .mask:
            Picker("",selection:doc.block(item,\.cover)) {
                Text(tr("Заливка","Cover","Заливка")).tag(FilmCover.solid)
                Text(tr("Мозаїка","Pixels","Мозаика")).tag(FilmCover.pixels)
                Text(tr("Розмиття","Blur","Размытие")).tag(FilmCover.blur)
            }.labelsHidden().pickerStyle(.segmented)
            if item.cover == .solid { rgb(tr("Колір","Color","Цвет"),doc.block(item,\.color)) }
            else { bar(tr("Сила","Strength","Сила"),doc.block(item,\.size),0.005...0.35,suffix:"",scale:1000) }
            hint(tr("Для приватних даних вибери суцільну заливку без переходу.",
                    "For private information, use an opaque cover with zero fade.",
                    "Для личных данных выбери сплошную заливку без перехода."))
        }
        if !item.effect.changesTime {
            Divider()
            bar(tr("Поява й зникнення","Fade in and out","Появление и исчезновение"),doc.block(item,\.fade),
                0...max(item.fade,min(5,item.length/2)),suffix:tr(" с"," s"," с"),scale:1)
        }
        Divider()
        limits(item)
    }
    private func limits(_ item:FilmBlock) -> some View {
        HStack(spacing:10) {
            ForEach([true,false],id:\.self) { leading in
                let binding = Binding<Double>(get:{ leading ? item.start:item.end },set:{ t in
                    let value = FilmLanes.moved(item,edge:leading ? .leading:.trailing,
                                                delta:t-(leading ? item.start:item.end),duration:doc.duration,step:doc.step)
                    doc.modify(item.id,group:leading ? "leading":"trailing") { $0 = value }
                })
                VStack(alignment:.leading,spacing:6) {
                    head(leading ? tr("Початок","Start","Начало"):tr("Кінець","End","Конец"))
                    HStack(spacing:4) {
                        TextField("",value:binding,format:.number.precision(.fractionLength(2))).monospacedDigit()
                        Stepper("",value:binding,in:0...doc.duration,step:doc.step).labelsHidden()
                    }
                }
            }
        }
    }
    private func presets(_ item:FilmBlock,_ values:[Double]) -> some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:4),spacing:5) {
            ForEach(values,id:\.self) { v in
                Button {
                    doc.modify(item.id) { $0.value = v }
                } label:{
                    Text(String(format:"%g",v)+(item.effect == .hold ? tr(" с"," s"," с"):"×"))
                        .font(.system(size:11,weight:.semibold))
                        .frame(maxWidth:.infinity,minHeight:23)
                        .foregroundStyle(item.value == v ? StudioInk.on(skin.accent):Color.primary)
                        .background(item.value == v ? StudioInk.rgb(skin.accent):Color.primary.opacity(0.09),in:RoundedRectangle(cornerRadius:5))
                }.buttonStyle(.plain)
            }
        }
    }
}
