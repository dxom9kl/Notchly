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
    private let urls = ["DuckDuckGo":"https://duckduckgo.com/","Google":"https://www.google.com/search","Bing":"https://www.bing.com/search","YouTube":"https://www.youtube.com/results"]
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            TextField(tr("Пошуковий запит","Search the web"),text:$text)
                .font(.system(size:20)).textFieldStyle(.plain).focused($focus)
                .onSubmit { search() }.padding(13).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:13))
            HStack {
                Picker("",selection:store.textBinding("widget.search","DuckDuckGo")) {
                    ForEach(urls.keys.sorted(),id:\.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize()
                Spacer()
                Button(tr("Пошук","Search"),action:search).disabled(text.isEmpty)
            }
        }.onAppear { focus = true }
    }
    private func search() {
        let engine = store.options.preferences["widget.search"] ?? "DuckDuckGo"
        guard let base = urls[engine],var parts = URLComponents(string:base),!text.isEmpty else { return }
        parts.queryItems = [URLQueryItem(name:engine == "YouTube" ? "search_query":"q",value:text)]
        if let url = parts.url { close(); NSWorkspace.shared.open(url) }
    }
}

struct WidgetEmojiPanel: View {
    let clipboard:Clipboard
    let close:()->Void
    @State private var search = ""
    private let inventory = Array("😀😃😄😁😆😅😂🤣🥲☺️😊😇🙂🙃😉😌😍🥰😘😋😛🤪🧐🤓😎🥳😏😒😞😔😢😭😡🤬🤯😳🥵🥶😱🤔🤫🤗🫡🫠😴🤖👻🐹🐶🐱🦊🐼🐯🐸🐣🦋🐠🌿🌼🌹🌈🌞🌙⭐️✨💫🌊🔥⚡️❄️❤️💛💚💙💜🖤🤍🩷💖💯✅❌🚀🎯🍎☕️🎮💻📷🎵🧠💡👍👎👊🙏🙌🤝👋✌️👌👏💪👇👉👀🫶🛠️📌⚠️📎🔔❓➜⇧↩⌥⌘⌃⇥")
    private var filtered:[Character] {
        if search.isEmpty { return inventory }
        return inventory.filter { c in
            String(c).contains(search) || c.unicodeScalars.contains { $0.properties.name?.localizedCaseInsensitiveContains(search) == true }
        }
    }
    var body:some View {
        VStack {
            TextField(tr("Назва emoji англійською","Search emoji"),text:$search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:35),spacing:4)],spacing:7) {
                    ForEach(filtered,id:\.self) { c in
                        Button { clipboard.put(text:String(c)); close() } label: { Text(String(c)).font(.system(size:24)).frame(width:35,height:35) }
                            .buttonStyle(DockPressStyle()).help(c.unicodeScalars.first?.properties.name ?? "")
                    }
                }
            }
            Button(tr("Усі символи macOS…","All macOS characters…")) { close(); NSApp.orderFrontCharacterPalette(nil) }
        }
    }
}

struct WidgetShortcutPanel: View {
    @ObservedObject var store:DockStore
    let entry:DockEntry
    let profile:UUID
    let close:()->Void
    @State private var name = ""
    @State private var failed = false
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(tr("Укажи назву зі Швидких команд macOS.","Enter the exact name from Shortcuts.")).foregroundStyle(.secondary)
            TextField(tr("Назва команди","Shortcut name"),text:$name).textFieldStyle(.roundedBorder)
            HStack {
                Button(tr("Зберегти","Save")) { save() }.disabled(name.isEmpty)
                Button(tr("Запустити","Run")) {
                    save()
                    var components = URLComponents(string:"shortcuts://run-shortcut")
                    components?.queryItems = [.init(name:"name",value:name)]
                    if let url = components?.url,NSWorkspace.shared.open(url) { close() }
                    else { failed = true }
                }.disabled(name.isEmpty)
                Spacer()
                Button(tr("Команди…","Shortcuts…")) { NSWorkspace.shared.open(URL(string:"shortcuts://")!) }
            }
            if failed { Text(tr("Не вдалося відкрити Команди.","Couldn’t open Shortcuts.")).foregroundStyle(.orange) }
        }.onAppear { name = entry.options["name"] ?? "" }
    }
    private func save() { store.edit(entry.id,profile:profile) { $0.options["name"] = name; $0.alias = name } }
}

struct WidgetCapturePanel: View {
    @ObservedObject var shots:Shots
    let store:DockStore
    let history: Bool
    let close:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if !history {
                DockAction(title:tr("Вибрати область","Capture area"),symbol:"viewfinder",detail:shots.options.area.label) { start(.area) }
                DockAction(title:tr("Увесь екран","Capture screen"),symbol:"display",detail:shots.options.screen.label) { start(.screen) }
                DockAction(title:tr("Розпізнати текст","Recognize text"),symbol:"text.viewfinder",detail:shots.options.words.label) { start(.words) }
                DockAction(title:tr("Вибрати колір","Pick a color"),symbol:"eyedropper") { close(); DockColorPicker.pick(shots) }
                Divider()
            }
            HStack {
                Text(tr("Останні знімки","Recent captures")).font(.headline)
                Spacer()
                Button(tr("Студія","Studio")) { close(); store.showStudio() }.buttonStyle(.link)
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
            if let image { Image(nsImage:image).resizable().scaledToFill() }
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
