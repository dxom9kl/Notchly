import SwiftUI
import AppKit

extension StudioSettings {
    @ViewBuilder var thumbnails:some View {
        heading(tr("Сповіщення","Notifications","Уведомления"))
        group {
            row(tr("Після знімка","After capture","После снимка")) {
                Picker("",selection:Binding<String>(get:{
                    if center.options.flag("thumb.show") { return "thumb" }
                    return hub.options.shots.card ? "card":"off"
                },set:{ choice in
                    hub.options.shots.card = choice == "card"
                    center.options.setFlag("thumb.show",choice == "thumb")
                })) {
                    Text(tr("Вимкнено","Off")).tag("off")
                    Text(tr("Чолка","Notch","Чёлка")).tag("card")
                    Text(tr("Мініатюра","Thumbnail","Миниатюра")).tag("thumb")
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:310)
            }
            if center.options.flag("thumb.show") {
                divider
                corner("thumb.corner")
                divider
                row(tr("Масштаб","Scale","Масштаб")) { percent(number("thumb.size",1,0.5...2),0.5...2) }
                divider
                row(tr("Сховати через","Dismiss after","Скрывать через")) {
                    let seconds = number("thumb.seconds",7,0...60)
                    Stepper(value:seconds,in:0...60,step:1) {
                        Text(seconds.wrappedValue < 1 ? tr("Ніколи","Never","Никогда"):"\(Int(seconds.wrappedValue)) "+tr("с","s","с"))
                    }.fixedSize()
                }
                divider
                toggle(tr("Стос знімків","Stack recent captures","Стопка снимков"),flag("thumb.stack",true))
                divider
                toggle(tr("Увесь кадр","Fit the whole image","Вписывать целиком"),flag("thumb.fit",true))
            }
        }
    }
    func corner(_ key:String) -> some View {
        row(tr("Кут","Corner","Угол")) {
            Picker("",selection:value(key,"br")) {
                ForEach(["tl","tr","bl","br"],id:\.self) { code in
                    let direction = (code.hasPrefix("t") ? "up":"down")+"."+(code.hasSuffix("l") ? "left":"right")
                    Image(systemName:"arrow."+direction).tag(code)
                }
            }.pickerStyle(.segmented).labelsHidden().frame(width:195)
        }
    }
    @ViewBuilder var scrolling:some View {
        heading(StudioCommand.scroll.title)
        group {
            toggle(tr("Гортати автоматично","Scroll automatically","Прокручивать автоматически"),flag("scroll.auto"),
                   tr("Потрібен універсальний доступ. Зупинка при зміні вікна.",
                      "Requires Accessibility. Scrolling stops if the front window changes.",
                      "Нужен универсальный доступ. Прокрутка останавливается при смене активного окна."))
            divider
            row(tr("Швидкість","Speed","Скорость")) {
                choice("scroll.speed","1",[("0","0.5×"),("1","1×"),("2","1.5×"),("3","2×")])
            }
            divider
            row(tr("Висота, пікселі","Height in pixels","Высота в пикселях")) {
                choice("scroll.maximum","30000",[("5000","5 000"),("10000","10 000"),("20000","20 000"),
                    ("30000","30 000"),("0",tr("За пам’яттю","Memory limit","По доступной памяти"))])
            }
        }
    }
    @ViewBuilder var recording:some View {
        group {
            HStack {
                ForEach([StudioCommand.recordArea,.recordScreen,.gif]) { action in
                    Button { center.perform(action) } label:{
                        Label(action.title,systemImage:action.symbol).frame(maxWidth:.infinity).lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }.padding(.vertical,12)
            divider
            row(tr("Кадрів за секунду","Frames per second","Кадров в секунду")) {
                Picker("",selection:value("film.fps","30")) {
                    ForEach(["15","24","30","60","120"],id:\.self) { fps in Text(fps).tag(fps) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:260)
            }
            divider
            row(tr("Відлік","Countdown","Отсчёт")) {
                Picker("",selection:value("film.count","3")) {
                    ForEach(["0","3","5","10","30"],id:\.self) { count in Text(count+" "+tr("с","s","с")).tag(count) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:260)
            }
            divider
            toggle(tr("Рамка й таймер","Frame and timer","Рамка и таймер"),flag("film.hud",true))
            divider
            toggle(tr("Вказівник","Pointer","Указатель"),flag("film.cursor",true))
            divider
            toggle(tr("Підсвічувати клацання","Highlight clicks","Подсвечивать щелчки"),flag("film.click",true))
        }
        heading(tr("Звук і камера","Audio and camera","Звук и камера"))
        group {
            toggle(tr("Звук програм","System audio","Системный звук"),flag("film.system"))
            divider
            toggle(tr("Мікрофон","Microphone","Микрофон"),flag("film.mic"))
            divider
            toggle(tr("Камера","Camera","Камера"),flag("film.camera"))
            if center.options.flag("film.camera") {
                divider
                corner("film.corner")
                divider
                row(tr("Розмір","Size","Размер")) {
                    let size = number("film.cameraSize",165,80...480)
                    Slider(value:size,in:80...480,step:5).frame(width:140)
                    Text("\(Int(size.wrappedValue)) pt").monospacedDigit()
                }
                divider
                toggle(tr("Коло","Circle","Круг"),flag("film.circle",true))
            }
        }
        heading(tr("Після завершення","After recording","После записи"))
        group {
            row(tr("Дія","Action","Действие")) {
                choice("film.finish","edit",[("edit",tr("Редактор","Editor","Редактор")),("show","Finder"),
                                             ("copy",tr("Скопіювати","Copy")),("both",tr("Зберегти й скопіювати","Save and copy","Сохранить и скопировать"))])
            }
            divider
            let path = center.defaults.string(forKey:"studio.film.folder")
            row(tr("Папка для відео","Recording folder","Папка для видео"),((path ?? shots.folder.path) as NSString).abbreviatingWithTildeInPath) {
                if path != nil {
                    Button(tr("Скинути","Reset")) { center.defaults.removeObject(forKey:"studio.film.folder");center.objectWillChange.send() }
                }
                Button(tr("Вибрати…","Choose…")) {
                    let dialog = NSOpenPanel()
                    dialog.canChooseFiles = false;dialog.canChooseDirectories = true;dialog.canCreateDirectories = true
                    if dialog.runModal() == .OK,let folder = dialog.url {
                        center.defaults.set(folder.path,forKey:"studio.film.folder");center.objectWillChange.send()
                    }
                }
            }
        }
        Text(tr("Перед записом можна перевірити джерела. Доступ до камери та мікрофона запитується лише при запуску.",
                "Review sources before starting. Camera and microphone access are requested only when you start recording.",
                "Перед записью можно проверить источники. Доступ к камере и микрофону запрашивается только при запуске записи."))
            .font(.callout).foregroundStyle(.secondary)
    }
}
