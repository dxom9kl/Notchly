import AppKit
import SwiftUI

struct WidgetUnitsPanel:View {
    let clipboard:Clipboard
    @State private var family = UnitFamily.length
    @State private var amount = "1"
    @State private var left = 0
    @State private var right = 1
    @State private var done = false
    private var result:String? { family.convert(amount,from:left,to:right) }
    var body:some View {
        VStack(spacing:16) {
            Picker("",selection:$family) {
                ForEach(UnitFamily.allCases,id:\.self) { Text($0.title).tag($0) }
            }.labelsHidden().onChange(of:family) { _,_ in left = 0; right = 1; done = false }
            HStack {
                TextField(family == .height && left == 1 ? "5′ 10″":"0",text:$amount)
                    .font(.system(size:22,weight:.medium,design:.rounded)).textFieldStyle(.plain)
                unit($left)
            }.padding(13).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
            Button {
                let next = right; right = left; left = next; done = false
            } label: { Image(systemName:"arrow.up.arrow.down.circle.fill").font(.system(size:25)) }.buttonStyle(.plain)
            HStack {
                Text(result ?? "—").lineLimit(1).minimumScaleFactor(0.42).font(.system(size:24,weight:.semibold,design:.rounded))
                Spacer()
                unit($right)
            }.padding(13).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
            Button {
                if let result { clipboard.put(text:result); done = true }
            } label: { Label(done ? tr("Скопійовано","Copied"):tr("Копіювати","Copy"),systemImage:done ? "checkmark":"doc.on.doc") }.disabled(result == nil)
        }.onChange(of:result) { _,_ in done = false }
    }
    private func unit(_ selection:Binding<Int>) -> some View {
        Picker("",selection:selection) {
            ForEach(Array(family.units.enumerated()),id:\.offset) { i,unit in Text(unit.0).tag(i) }
        }.labelsHidden().fixedSize()
    }
}

struct WidgetWebSearch: View {
    @ObservedObject var store:DockStore
    let close:()->Void
    @State private var text = ""
    @FocusState private var focus:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            TextField(tr("Пошуковий запит","Search the web"),text:$text)
                .font(.system(size:20)).textFieldStyle(.plain).focused($focus)
                .onSubmit { search() }.padding(13).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:13))
            HStack {
                Picker("",selection:store.textBinding("widget.search","DuckDuckGo")) {
                    ForEach(DockSearch.urls.keys.sorted(),id:\.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize()
                Spacer()
                Button(tr("Пошук","Search"),action:search).disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.onAppear { focus = true }
    }
    private func search() {
        let engine = store.options.preferences["widget.search"] ?? "DuckDuckGo"
        if let url = DockSearch.query(text,engine:engine) { close(); NSWorkspace.shared.open(url) }
    }
}

struct WidgetEmojiPanel: View {
    let clipboard:Clipboard
    let close:()->Void
    @State private var search = ""
    @AppStorage("widget.emojiTone") private var tone = 0
    @AppStorage("widget.recentEmoji") private var recent = ""
    @FocusState private var focus:Bool
    private var used:[String] { recent.split(separator:" ").map(String.init) }
    private var filtered:[Character] { EmojiList.choices(search,recent:used,tone:tone) }
    private func copy(_ emoji:Character) {
        recent = EmojiList.adding(emoji,to:used).joined(separator:" ")
        clipboard.put(text:String(emoji));close()
    }
    var body:some View {
        VStack(spacing:11) {
            HStack {
                TextField(tr("Пошук emoji","Search emoji","Найти эмодзи"),text:$search).textFieldStyle(.roundedBorder).focused($focus)
                    .onSubmit { if let first = filtered.first { copy(first) } }
                Picker(tr("Тон","Tone","Оттенок"),selection:$tone) {
                    ForEach(EmojiList.tones.indices,id:\.self) { n in
                        Text(String(EmojiList.color("👍",tone:n))).tag(n)
                    }
                }.labelsHidden().fixedSize()
            }
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:35),spacing:4)],spacing:7) {
                    ForEach(filtered,id:\.self) { c in
                        Button { copy(c) } label: { Text(String(c)).font(.system(size:24)).frame(width:35,height:35) }
                            .buttonStyle(DockPressStyle()).help(c.unicodeScalars.first?.properties.name ?? "")
                    }
                }
            }.overlay {
                if filtered.isEmpty { Text(tr("Нічого не знайдено","Nothing found","Ничего не найдено")).font(.callout).foregroundStyle(.secondary) }
            }
            HStack {
                Button(tr("Усі символи macOS…","All macOS characters…")) { close(); NSApp.orderFrontCharacterPalette(nil) }
                Spacer()
                if !recent.isEmpty { Button(tr("Прибрати недавні","Clear recents","Очистить недавние")) { recent = "" }.buttonStyle(.link) }
            }
        }.onAppear { focus = true }
    }
}

struct WidgetCapturePanel: View {
    @ObservedObject var shots:Shots
    let store:DockStore
    let history: Bool
    let close:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if !history {
                DockAction(title:tr("Область або вікно","Area or window","Область или окно"),symbol:"viewfinder",detail:shots.options.area.label) { start(.area) }
                DockAction(title:tr("Увесь екран","Capture screen"),symbol:"display",detail:shots.options.screen.label) { start(.screen) }
                DockAction(title:tr("Розпізнати текст","Recognize text"),symbol:"text.viewfinder",detail:shots.options.words.label) { start(.words) }
                HStack {
                    DockAction(title:tr("Вибрати колір","Pick a color"),symbol:"eyedropper") { close(); DockColorPicker.pick(shots) }
                    Picker(tr("Формат кольору","Color format","Формат цвета"),selection:$shots.colorFormat) {
                        ForEach(SampleColorFormat.allCases,id:\.self) { format in Text(format.rawValue).tag(format) }
                    }.labelsHidden().fixedSize()
                }
                Divider()
            }
            HStack {
                Text(tr("Останні знімки","Recent captures")).font(.headline)
                Spacer()
                Button(tr("Студія","Studio")) { close(); store.showStudio() }.buttonStyle(.link)
            }
            if shots.unavailable > 0 {
                Label(tr("Оригіналів поза доступом","Unavailable originals","Недоступных оригиналов")+" · \(shots.unavailable)",systemImage:"icloud.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if shots.items.isEmpty { Text(tr("Тут поки що порожньо","No captures yet")).foregroundStyle(.secondary).font(.callout) }
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:98),spacing:8)],spacing:8) {
                    ForEach(shots.items) { shot in
                        Button { close(); shots.edit(shot) } label: { DockPictureTile(shot:shot) }.buttonStyle(.plain)
                            .onDrag { NSItemProvider(object:shot.url as NSURL) }
                            .contextMenu {
                                Button(tr("Копіювати","Copy")) { shots.copy(shot) }
                                Button(tr("Закріпити","Pin")) { shots.pin(shot) }
                                Button(tr("Показати у Finder","Reveal in Finder")) { shots.reveal(shot) }
                            }
                    }
                }
            }
        }.onAppear { shots.look() }
    }
    private func start(_ kind:CaptureKind) { close(); shots.capture(kind) }
}

struct DockPictureTile: View {
    let shot:Shot
    @State private var image:NSImage?
    var body:some View {
        Group {
            if let image { Image(nsImage:image).filling() }
            else { Image(systemName:"photo") }
        }.frame(maxWidth:.infinity).frame(height:72).clipShape(RoundedRectangle(cornerRadius:9))
            .task(id:shot.id) {
                let file = shot.url
                let picture = await Task.detached(priority:.utility) { () -> NSImage? in
                    guard let src = CGImageSourceCreateWithURL(file as CFURL,nil),let image = CGImageSourceCreateThumbnailAtIndex(src,0,
                          [kCGImageSourceThumbnailMaxPixelSize:296,kCGImageSourceCreateThumbnailFromImageAlways:true,
                           kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else { return nil }
                    return NSImage(cgImage:image,size:.zero)
                }.value
                if !Task.isCancelled { image = picture }
            }
    }
}

@MainActor enum DockColorPicker {
    private static var sampler:NSColorSampler?
    static func pick(_ shots:Shots) {
        guard sampler == nil else { return }
        let tool = NSColorSampler()
        sampler = tool
        tool.show { color in
            Task { @MainActor in
                defer { sampler = nil }
                guard let c = color?.usingColorSpace(.sRGB) else { return }
                let channels = [c.redComponent,c.greenComponent,c.blueComponent].map { Int((min(1,max(0,$0))*255).rounded()) }
                shots.picked(String(format:"#%02X%02X%02X",channels[0],channels[1],channels[2]))
            }
        }
    }
}
