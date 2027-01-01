import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension StudioSettings {
    @ViewBuilder var editor:some View {
        group {
            HStack(spacing:10) {
                ForEach(StudioSkin.names.indices,id:\.self) { i in
                    let name = StudioSkin.names[i]
                    Button { center.options.options["skin"] = name } label:{
                        VStack(spacing:6) {
                            StudioSwatch(skin:StudioSkin.presets[i])
                                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(
                                    value("skin","Graphite").wrappedValue == name ? settingsAccent:.clear,lineWidth:2))
                            Text(name).font(.caption).lineLimit(1).minimumScaleFactor(0.72)
                        }.frame(maxWidth:.infinity)
                    }.buttonStyle(.plain)
                }
            }.padding(.vertical,10)
            divider
            row(tr("Власні кольори","Custom colors","Свои цвета")) {
                let skin = center.options.skin
                color("accent",skin.accent,tr("Акцент","Accent","Акцент"))
                color("panel",skin.panel,tr("Панель","Panel","Панель"))
                color("canvas",skin.canvas,tr("Полотно","Canvas","Холст"))
            }
            divider
            toggle(tr("Копія подвійним клацанням","Copy on double click","Копировать двойным щелчком"),$center.options.doubleClick)
            divider
            toggle(tr("Закривати після копіювання","Close after copying","Закрывать после копирования"),$center.options.closeOnCopy)
            divider
            row(tr("Скасувати та повторити","Undo and redo","Отмена и повтор")) {
                Picker("",selection:value("undo","Z")) {
                    ForEach(StudioSkin.undoLetters,id:\.self) { key in Text("⌘"+key+"  ·  ⇧⌘"+key).tag(key) }
                }.labelsHidden().fixedSize()
            }
        }
        heading(tr("Інструменти та клавіші","Tools and keys","Инструменты и клавиши"))
        group {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:205),spacing:24)],alignment:.leading,spacing:14) {
                ForEach(StudioTool.allCases) { tool in
                    HStack(spacing:7) {
                        Image(systemName:tool.symbol).frame(width:20)
                        Text(tool.title).lineLimit(1)
                        Spacer(minLength:3)
                        Menu {
                            ForEach(Array("abcdefghijklmnopqrstuvwxyz").map(String.init),id:\.self) { key in
                                Button(key.uppercased()) { center.options.rebind(tool,to:key) }
                            }
                        } label:{
                            Text(center.options.letter(tool).uppercased()).font(.system(size:12,weight:.medium,design:.monospaced))
                        }.menuStyle(.borderlessButton).frame(width:32)
                        Toggle("",isOn:visible(tool,\.tools)).labelsHidden().controlSize(.small)
                            .accessibilityLabel(tool.title).disabled(tool == .select)
                    }
                }
            }.padding(.vertical,14)
        }
        heading(tr("Дії","Actions","Действия"))
        group {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:205),spacing:24)],alignment:.leading,spacing:14) {
                ForEach(StudioAction.allCases.filter { $0 != .upload || center.cloud.active }) { action in
                    HStack {
                        Image(systemName:action.symbol).frame(width:20)
                        Text(action.title).lineLimit(1)
                        Spacer()
                        Toggle("",isOn:visible(action,\.actions)).labelsHidden().disabled(action == .save)
                            .controlSize(.small).accessibilityLabel(action.title)
                    }
                }
            }.padding(.vertical,14)
        }
    }
    func visible<T:CaseIterable & Hashable>(_ item:T,_ path:WritableKeyPath<StudioOptions,[T]>) -> Binding<Bool> {
        .init(get:{ center.options[keyPath:path].contains(item) },set:{ on in
            var visible = Set(center.options[keyPath:path])
            if on { visible.insert(item) } else { visible.remove(item) }
            if (item as? StudioAction) == .upload { center.options.options["upload.hidden"] = on ? nil:"1" }
            center.options[keyPath:path] = T.allCases.filter(visible.contains)
        })
    }
    func color(_ field:String,_ current:UInt32,_ label:String) -> some View {
        ColorPicker(label,selection:.init(get:{ StudioInk.rgb(current) },set:{ color in
            var next = center.options
            for (key,rgb) in [("canvas",next.skin.canvas),("accent",next.skin.accent),("panel",next.skin.panel)] {
                next.options["skin."+key] = String(key == field ? StudioInk.hex(color):rgb,radix:16)
            }
            next.options["skin"] = "custom";center.options = next
        }),supportsOpacity:false).controlSize(.small)
    }
    @ViewBuilder var files:some View {
        heading(tr("Відео з Finder","Videos from Finder","Видео из Finder"))
        group {
            row(tr("Відкривати в","Open in","Открывать в"),"MP4, M4V, MOV") {
                Picker("",selection:flag(VideoFormat.playbackKey,true)) {
                    Text(tr("Плеєр","Player","Плеер")).tag(true)
                    Text("Studio").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width:180)
            }
            divider
            row(tr("Програма для відео","Default video app","Приложение для видео"),
                tr("Вибери формати для Notchly.","Choose which formats open in Notchly.","Выбери форматы для Notchly.")) {
                Button(VideoDefaults.title) { VideoDefaults.choose() }
            }
        }
        heading(tr("Знімки","Screenshots","Снимки экрана"))
        group {
            row(tr("Папка","Folder"),(shots.folder.path as NSString).abbreviatingWithTildeInPath) {
                Button(tr("Показати","Show")) {
                    do {
                        try FileManager.default.createDirectory(at:shots.folder,withIntermediateDirectories:true)
                        NSWorkspace.shared.open(shots.folder)
                    } catch { message = error.localizedDescription }
                }
                Button(tr("Вибрати…","Choose…"),action:choose)
            }
            divider
            row(tr("Формат","Format","Формат")) {
                Picker("",selection:$center.options.format) {
                    ForEach(StudioFormat.allCases.filter(\.supported)) { format in Text(format.title).tag(format) }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth:330)
            }
            if center.options.format != .png {
                divider
                row(tr("Якість","Quality","Качество")) { percent($center.options.quality,0.05...1) }
            }
            divider
            toggle(tr("Звичайний розмір","Standard size","Обычный размер"),$center.options.standard,
                   tr("Зменшити зображення Retina до 1×.","Scale Retina images down to 1×.","Уменьшать снимки Retina до 1×."))
            divider
            toggle(tr("Запитувати шлях","Ask where to save","Спрашивать путь"),$center.options.ask)
            divider
            toggle(tr("Додати вибраний формат і TIFF у буфер","Include chosen format and TIFF when available","Добавлять выбранный формат и TIFF в буфер"),$center.options.compatible)
            divider
            toggle(tr("Копіювати шлях після збереження","Copy path on save","Копировать путь после сохранения"),$center.options.copyPath)
        }
        heading(tr("Назви файлів","File names","Имена файлов"))
        group {
            field(tr("Знімок","Screenshot"),$center.options.stillName)
            divider
            field(tr("Відео","Video","Видео"),$center.options.movieName)
            divider
            toggle(tr("Назва програми","App name","Название приложения"),$center.options.showApp)
        }
        heading(tr("Історія","History"))
        group {
            row(tr("Зберігати на Mac","Keep on Mac","Хранить на Mac")) {
                Picker("",selection:$center.options.limit) {
                    Text(tr("Ніколи","Never","Никогда")).tag(0)
                    ForEach([5,10,20,30,50],id:\.self) { value in Text(String(value)).tag(value) }
                    Text(tr("Без обмежень","Unlimited","Без ограничений")).tag(-1)
                }.fixedSize().labelsHidden()
            }
            divider
            toggle(tr("Нещодавно змінені спочатку","Edited most recently first","Последние правки сверху"),$center.options.newestEdit)
            divider
            toggle(tr("Включати скопійовані знімки","Include copied captures","Включать скопированные снимки"),flag("history.copies"))
            divider
            toggle(tr("Зберігати шари","Keep layers","Хранить слои"),$center.options.editable,
                   tr("Студія збереже вихідне зображення. При обрізанні чи приховуванні залишиться тільки видимий результат.",
                      "Keeps the source image. Cropped and redacted pictures retain only the visible result.",
                      "Студия сохранит исходное изображение. При обрезке или закрашивании останется только видимый результат."))
            divider
            row(tr("Очистити локальну історію","Clear local history","Очистить локальную историю")) {
                Button(tr("Очистити…","Clear…","Очистить…"),role:.destructive) { center.clear() }
            }
        }
    }

    private func field(_ label:String,_ path:Binding<String>) -> some View {
        row(label,StudioNaming.base(path.wrappedValue,name:label,app:"Notchly",size:.init(width:1280,height:720),
                                    includeApp:center.options.showApp)) {
            TextField(StudioNaming.photo,text:Binding(get:{ path.wrappedValue },set:{ path.wrappedValue = String($0.prefix(120)) }))
                .textFieldStyle(.roundedBorder).frame(maxWidth:220)
            Menu {
                ForEach(["name","date","time","size","app"],id:\.self) { field in
                    Button("{"+field+"}") { path.wrappedValue = String((path.wrappedValue+" {"+field+"}").prefix(120)) }
                }
            } label:{ Image(systemName:"plus.circle") }.fixedSize().menuStyle(.borderlessButton)
        }
    }
    private func choose() {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true;dialog.canChooseFiles = false;dialog.canCreateDirectories = true
        dialog.directoryURL = shots.folder
        if dialog.runModal() == .OK,let url = dialog.url { hub.options.shots.folder = url.path }
    }

    @ViewBuilder var advanced:some View {
        group {
            toggle(tr("Переклад через Google Cloud","Google Cloud translation","Перевод через Google Cloud"),$center.options.online,
                   tr("Лише за кнопкою. Текст буде передано Google. Ключ не зберігається.",
                      "Only on request. The text will be sent to Google. The key is never saved.",
                      "Только по нажатию. Текст будет отправлен Google. Ключ не сохраняется."))
            divider
            toggle(tr("Посилання для команд","Command links","Ссылки для команд"),$center.options.urls,
                   StudioRoute.scheme+"://history · "+tr("Завжди запитувати","Always ask","Всегда с подтверждением"))
        }
        group {
            row(tr("Перенести параметри Студії","Transfer Studio settings","Перенести настройки Студии"),
                tr("Без файлів, дозволів та історії.","Excludes files, permissions and history.","Без файлов, разрешений и истории.")) {
                Button(tr("Експорт…","Export…","Экспорт…")) { backup() }
                Button(tr("Імпорт…","Import…","Импорт…")) { restore() }
            }
            divider
            row(tr("Діагностика екранів","Display diagnostics","Диагностика экранов"),
                tr("Тільки розміри екранів, масштаб і стан дозволу.","Only screen sizes, scale and permission state.",
                   "Только размеры экранов, масштаб и состояние разрешения.")) {
                Button(tr("Скопіювати","Copy")) {
                    var rows = ["Screen capture \(shots.source.allowed())"]
                    for (i,screen) in NSScreen.screens.enumerated() {
                        let s = screen.frame.size
                        rows.append("\(i+1)  \(Int(s.width)) × \(Int(s.height))  @\(screen.backingScaleFactor)×")
                    }
                    center.copyText(rows.joined(separator:"\n"))
                    message = tr("Скопійовано","Copied")
                }
            }
        }
        if !shots.allowed {
            Button(tr("Дозволити запис екрана…","Allow Screen Recording…","Разрешить запись экрана…"),action:shots.ask)
        }
    }
    private func backup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json];panel.nameFieldStringValue = "Notchly Studio.json"
        guard panel.runModal() == .OK,let url = panel.url else { return }
        do { try center.options.backup().write(to:url,options:.atomic) }
        catch { message = error.localizedDescription }
    }
    private func restore() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK,let url = panel.url else { return }
        guard let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size <= 1_000_000,
              let data = try? Data(contentsOf:url),let options = center.options.importing(data) else {
            message = tr("Неправильний файл параметрів.","Invalid preferences file.","Неверный файл настроек.");return
        }
        let alert = NSAlert()
        alert.messageText = tr("Замінити параметри Студії?","Replace Studio settings?","Заменить настройки Студии?")
        alert.informativeText = url.lastPathComponent
        alert.addButton(withTitle:tr("Скасувати","Cancel"));alert.addButton(withTitle:tr("Замінити","Replace","Заменить"))
        if alert.runModal() == .alertSecondButtonReturn { center.options = options }
    }
}

private struct StudioSwatch:View {
    let skin:StudioSkin
    var body:some View {
        VStack(spacing:4) {
            HStack(spacing:2) {
                ForEach([Color.red,.yellow,.green].indices,id:\.self) { i in
                    Circle().fill([Color.red,.yellow,.green][i]).frame(width:3,height:3)
                }
                Spacer()
            }.frame(height:9).padding(.horizontal,5).background(StudioInk.rgb(skin.panel))
            Spacer()
            HStack(spacing:4) {
                RoundedRectangle(cornerRadius:2).fill(StudioInk.rgb(skin.accent)).frame(width:9,height:9)
                Image(systemName:"pencil.tip")
                Image(systemName:"circle")
            }.font(.system(size:7,weight:.medium)).foregroundStyle(.white)
                .padding(4).background(StudioInk.rgb(skin.panel),in:.rect(cornerRadius:4)).padding(.bottom,5)
        }.frame(height:53).background(StudioInk.rgb(skin.canvas)).clipShape(.rect(cornerRadius:9))
    }
}
