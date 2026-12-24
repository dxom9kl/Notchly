import SwiftUI
import AppKit

enum StudioReadMode { case text,translation,privacy }

struct StudioReadingPanel:View {
    let reading:StudioReading
    let page:StudioPage
    let online:Bool
    let copy:(String)->Void
    let apply:([StudioLayer])->Void
    let retry:(Bool)->Void
    let close:()->Void

    @State var mode:StudioReadMode
    @State private var selected = StudioPrivacy.normal
    @State private var target = AppLanguage.current.rawValue
    @State private var translated:[String]?
    @State private var original = true
    @State private var translating = false
    @State private var cloud = false
    @State private var entry = ""
    @State private var alert:String?
    @State private var request:Task<Void,Never>?
    @State private var copied = false

    private var shown:String {
        if !original,let translated { return translated.joined(separator:"\n") }
        return reading.text
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Picker("",selection:$mode) {
                    Text(tr("Текст і QR","Text and QR","Текст и QR")).tag(StudioReadMode.text)
                    Text(tr("Переклад","Translation","Перевод")).tag(StudioReadMode.translation)
                    Text(tr("Приховати","Redact")).tag(StudioReadMode.privacy)
                }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(translating)
                Spacer()
                if translating { ProgressView().controlSize(.small) }
                Menu {
                    Button(tr("Швидке розпізнавання","Fast recognition","Быстрое распознавание")) { retry(true) }
                    Button(tr("Точне розпізнавання","Accurate recognition","Точное распознавание")) { retry(false) }
                } label:{ Image(systemName:"arrow.clockwise") }.menuStyle(.borderlessButton).fixedSize()
                Button(action:close) { Image(systemName:"xmark") }.buttonStyle(.plain).help(tr("Закрити","Close"))
            }
            if mode == .privacy { privacy }
            else {
                if mode == .translation { translation }
                if let alert { Text(alert).foregroundStyle(.orange).font(.callout) }
                if reading.lines.isEmpty && reading.codes.isEmpty {
                    ContentUnavailableView(tr("Нічого не знайдено","No text or codes","Текст и коды не найдены"),systemImage:"text.viewfinder")
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            if !shown.isEmpty {
                                Text(shown).textSelection(.enabled).font(.system(size:15))
                                    .lineSpacing(3).frame(maxWidth:.infinity,alignment:.leading)
                            }
                            ForEach(reading.codes) { code in
                                HStack(spacing:12) {
                                    Image(systemName:"qrcode").font(.title)
                                    Text(code.value).font(.system(size:12.5,design:.monospaced)).lineLimit(4)
                                        .textSelection(.enabled)
                                    Spacer()
                                    Button { copy(code.value);copied = true } label:{ Image(systemName:"doc.on.doc") }
                                        .help(tr("Скопіювати","Copy"))
                                    if let url = code.url,online {
                                        Link(destination:url) { Image(systemName:"arrow.up.right.square") }.help(url.host ?? "URL")
                                    }
                                }.padding(11).background(.secondary.opacity(0.12),in:.rect(cornerRadius:10))
                            }
                        }.padding(13)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(.primary.opacity(0.045),in:.rect(cornerRadius:12))
                }
                actions
            }
        }.padding(22)
            .onChange(of:target) { _,_ in translated = nil;original = true;alert = nil }
            .onChange(of:mode) { _,now in original = now != .translation || translated == nil;alert = nil;copied = false }
            .onDisappear { request?.cancel();entry = "" }
    }

    private var privacy:some View {
        let blocks = reading.covers(selected,page:page)
        return VStack(alignment:.leading,spacing:14) {
            Label(tr("Перевір результат перед надсиланням. Автопошук може пропустити частину даних.",
                     "Check the result before sharing. Detection can miss private details.",
                     "Проверь результат перед отправкой. Автопоиск может пропустить личные данные."),systemImage:"eye.slash")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],spacing:13) {
                ForEach(StudioPrivacy.allCases) { filter in
                    let count = reading.covers([filter],page:page).count
                    Toggle(isOn:Binding(get:{selected.contains(filter)},set:{ yes in
                        if yes { selected.insert(filter) } else { selected.remove(filter) }
                    })) {
                        HStack(spacing:6) {
                            Text(filter.title)
                            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }.padding(17).background(.primary.opacity(0.04),in:.rect(cornerRadius:11))
            preview(blocks).frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack {
                Text(tr("Областей \(blocks.count)","\(blocks.count) regions","Областей \(blocks.count)")).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Закрити ділянки","Cover regions","Закрыть области")) { apply(blocks) }
                    .buttonStyle(.borderedProminent).disabled(blocks.isEmpty)
            }
        }
    }
    private func preview(_ blocks:[StudioLayer]) -> some View {
        Canvas { ctx,size in
            let map = page.map
            let s = min(size.width/map.size.width,size.height/map.size.height)
            ctx.translateBy(x:(size.width-s*map.size.width)/2,y:(size.height-s*map.size.height)/2)
            ctx.scaleBy(x:s,y:s)
            ctx.fill(Path(roundedRect:.init(origin:.zero,size:map.size),cornerRadius:7/s),with:.color(.secondary.opacity(0.2)))
            for line in reading.lines { ctx.fill(Path(line.box),with:.color(.secondary.opacity(0.22))) }
            for layer in blocks { ctx.fill(Path(layer.box.applying(map.transform)),with:.color(.blue)) }
        }
    }
    @ViewBuilder private var translation:some View {
        HStack {
            Picker("",selection:$target) {
                ForEach(StudioLanguages.codes,id:\.self) { key in
                    Text(StudioLanguages.name(key)).tag(key)
                }
            }.labelsHidden().frame(maxWidth:170)
            if online {
                Picker("",selection:$cloud) {
                    if #available(macOS 15,*) { Text("Apple").tag(false) }
                    Text("Google Cloud").tag(true)
                }.labelsHidden().frame(maxWidth:145)
            }
            Spacer()
            if !cloud {
                if #available(macOS 15,*) {
                    StudioAppleTranslation(lines:reading.lines.map(\.text),target:target,translating:$translating,done:result)
                } else {
                    Text("macOS 15+").foregroundStyle(.secondary)
                }
            }
        }.disabled(translating || reading.lines.isEmpty)
            .onAppear { if #unavailable(macOS 15.0) { cloud = online } }
        if cloud && online {
            Text(tr("Google отримає розпізнаний текст. Можлива плата за API. Ключ діє лише для цього запиту.",
                    "The recognized text will be sent to Google. API charges may apply. The key is used for this request only.",
                    "Распознанный текст отправится в Google. API может быть платным. Ключ используется для этого запроса."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                SecureField("Google Cloud Translation API key",text:$entry)
                Button(tr("Надіслати й перекласти","Send and translate","Отправить и перевести")) { send() }
                    .disabled(entry.isEmpty || translating || reading.lines.isEmpty)
            }
        }
        if translated != nil {
            Picker("",selection:$original) {
                Text(tr("Оригінал","Original")).tag(true)
                Text(tr("Переклад","Translation","Перевод")).tag(false)
            }.labelsHidden().pickerStyle(.segmented)
        }
    }
    private var actions:some View {
        HStack {
            let count = shown.split(whereSeparator:\.isWhitespace).count
            Text(tr("\(count) сл. · \(shown.count) зн.","\(count) words · \(shown.count) characters","\(count) сл. · \(shown.count) зн."))
                .monospacedDigit().font(.caption).foregroundStyle(.secondary)
            Spacer()
            if mode == .translation,let translated {
                Button(tr("На зображення","Apply to image","На снимок")) {
                    apply(reading.labels(translated,page:page))
                }.disabled(translating)
            } else if online,!shown.isEmpty,let url = searchURL {
                Link(destination:url) { Image(systemName:"magnifyingglass") }.help(tr("Знайти в інтернеті","Search the web","Поиск в интернете"))
            }
            Button {
                let text = shown.isEmpty ? reading.combined:shown
                if !text.isEmpty { copy(text);copied = true }
            } label:{
                Label(tr("Скопіювати","Copy"),systemImage:copied ? "checkmark":"doc.on.doc")
            }.disabled(reading.combined.isEmpty).buttonStyle(.borderedProminent)
        }
    }
    private var searchURL:URL? {
        var url = URLComponents()
        url.scheme = "https";url.host = "www.google.com";url.path = "/search"
        url.queryItems = [.init(name:"q",value:String(shown.prefix(350)))]
        return url.url
    }
    private func result(_ lines:[String]?,_ error:String?) {
        translated = lines;original = lines == nil;alert = error;copied = false
    }
    private func send() {
        let content = reading.lines.map(\.text),language = target,key = entry
        entry = "";translating = true
        request = Task { @MainActor in
            defer { translating = false }
            do {
                let translated = try await StudioCloudTranslation.translate(content,target:language,key:key)
                if !Task.isCancelled { result(translated,nil) }
            } catch {
                if !Task.isCancelled {
                    result(nil,tr("Перевір з’єднання й налаштування API.","Check the connection and API settings.","Проверь соединение и настройки API."))
                }
            }
        }
    }
}
