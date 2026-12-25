import SwiftUI

extension RecipeIssue {
    var title:String {
        switch self {
        case .folder:return tr("Папка недоступна.","The folder is unavailable.","Папка недоступна.")
        case .description:return tr("Перевір widget.json у папці.","Check widget.json in the folder.","Проверь widget.json в папке.")
        case .version:return tr("Потрібна версія формату 1.","Use version 1 of the widget format.","Нужна версия формата 1.")
        case .invalid:return tr("Перевір назви, файли та адреси.","Check names, files and addresses.","Проверь имена, файлы и адреса.")
        case .duplicate:return tr("Віджет із таким ID уже є.","This ID is already in use.","Виджет с таким ID уже есть.")
        case .large:return tr("Ліміт у 128 файлів і 6 МБ.","Limit of 128 files and 6 MB.","Лимит в 128 файлов и 6 МБ.")
        case .notAllowed:return tr("Потрібен твій дозвіл.","Waiting for your permission.","Нужно твоё разрешение.")
        case .changed:return tr("Вміст змінено. Перевір і дозволь ще раз.","Files changed. Review and approve again.","Файлы изменились. Проверь и разреши заново.")
        case .timeout:return tr("Час очікування вичерпано.","The command timed out.","Команда не успела ответить.")
        case .command:return tr("Не вдалося виконати команду.","Command failed.","Ошибка запуска команды.")
        case .invalidOutput:return tr("Потрібен текст або JSON до 64 КБ.","Use text or JSON up to 64 KB.","Нужен текст или JSON до 64 КБ.")
        case .web:return tr("Сторінку зупинено. Спробуй оновити.","Page stopped. Try reloading.","Страница остановлена. Попробуй обновить.")
        case .disabled:return tr("Прийом вимкнено.","Local updates are off.","Приём выключен.")
        }
    }
}

extension LocalWidgetRef {
    var icon:String { recipe.icon ?? (recipe.web ? "globe":receives ? "text.alignleft":"terminal") }
    var entry:DockEntry {
        DockEntry(kind:.widget,value:"user."+id,options:["localName":title,"localIcon":icon,"localWidth":String(units)])
    }
}

private extension WidgetPacket {
    var tint:Color {
        switch status.lowercased() {
        case "success","ok","done","online": return .green
        case "failed","failure","offline","error":return .red
        case "warning","running","busy":return .orange
        default:return .secondary
        }
    }
}

private struct LocalWidgetWebSurface:View {
    @ObservedObject var manager:LocalWidgets
    let ref:LocalWidgetRef
    let reading:WidgetReading
    let files:WidgetFiles
    let theme:DockTheme
    let panel,vertical:Bool
    var body:some View {
        let dark = panel ? !theme.bright:!(theme.bright || theme.paper)
        let accent = theme.accentRGB == 0xffffff ? "#579aff":String(format:"#%06x",theme.accentRGB)
        let style = WidgetWebStyle(dark:dark,vertical:vertical,accent:accent)
        LocalWebWidget(files:files,approval:ref.approval,panel:panel,
                       render:.init(payload:reading.packet?.data,style:style,date:reading.changed)) {
            manager.webError(ref.id,digest:files.digest)
        }
        .id(files.digest)
    }
}

struct LocalWidgetTile:View {
    @ObservedObject var manager:LocalWidgets
    let id:String
    let theme:DockTheme
    let vertical:Bool
    var body:some View {
        let value = manager.readings[id]
        let packet = value?.packet
        Group {
            if let issue = value?.issue {
                Image(systemName:issue == .notAllowed || issue == .changed ? "lock.fill":"exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.system(size:17)).help(issue.title)
            } else if let ref = manager.find(id),let value,let source = value.files,source.digest == ref.approval {
                LocalWidgetWebSurface(manager:manager,ref:ref,reading:value,files:source,theme:theme,panel:false,vertical:vertical)
            } else {
                VStack(spacing:2) {
                    HStack(spacing:4) {
                        if let packet,!packet.status.isEmpty { Circle().fill(packet.tint).frame(width:5,height:5) }
                        if let name = packet?.glyph { Image(systemName:name) }
                        Text(packet.flatMap { $0.title.isEmpty ? nil:$0.title } ?? manager.find(id)?.title ?? id)
                            .font(.system(size:12,weight:.semibold,design:.rounded))
                    }
                    if let packet,!packet.subtitle.isEmpty {
                        Text(packet.subtitle).font(.system(size:10)).opacity(0.72)
                    }
                    if let amount = packet?.progress {
                        ProgressView(value:amount).progressViewStyle(.linear).controlSize(.mini)
                    }
                }.lineLimit(1).minimumScaleFactor(0.74).padding(.horizontal,5)
            }
        }
        .foregroundStyle(theme.tileInk)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(theme.tileColor,in:RoundedRectangle(cornerRadius:12))
        .clipShape(RoundedRectangle(cornerRadius:12))
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(manager.find(id)?.title ?? id)
        .accessibilityValue(value?.issue?.title ?? packet?.title ?? "")
    }
}

struct LocalWidgetPanel:View {
    @ObservedObject var manager:LocalWidgets
    let id:String
    let theme:DockTheme
    let configure,close:()->Void
    var body:some View {
        let item = manager.find(id)
        let reading = manager.readings[id]
        VStack(spacing:8) {
            HStack(spacing:8) {
                Image(systemName:item?.icon ?? "square.dashed")
                Text(item?.title ?? id).font(.system(size:14,weight:.semibold)).lineLimit(1)
                Spacer()
                if reading?.busy == true { ProgressView().controlSize(.small) }
                else {
                    Button { manager.refresh(id) } label:{ Image(systemName:"arrow.clockwise") }
                        .help(tr("Оновити","Refresh"))
                }
                Button(action:configure) { Image(systemName:"slider.horizontal.3") }.help(tr("Налаштувати","Configure"))
                Button(action:close) { Image(systemName:"xmark") }.help(tr("Закрити","Close"))
            }.buttonStyle(.plain).padding(.horizontal,5)
            if let ref = item,let reading,let files = reading.files,files.digest == ref.approval,
               ref.recipe.panel != nil || reading.packet == nil {
                LocalWidgetWebSurface(manager:manager,ref:ref,reading:reading,files:files,theme:theme,panel:true,vertical:false)
            } else if let data = reading?.packet {
                ScrollView {
                    VStack(alignment:.leading,spacing:7) {
                        if !data.status.isEmpty { Label(data.status,systemImage:"circle.fill").foregroundStyle(data.tint) }
                        Text(data.title).font(.title2.weight(.semibold)).textSelection(.enabled)
                        Text(data.subtitle).foregroundStyle(.secondary).textSelection(.enabled)
                        if let progress = data.progress { ProgressView(value:progress) }
                        if let link = data.link { Link(link.host ?? "HTTPS",destination:link) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(8)
                }
            } else {
                VStack(spacing:10) {
                    Text((item == nil ? RecipeIssue.folder.title:reading?.issue?.title) ??
                         tr("Очікування даних","Waiting for data","Ожидание данных")).multilineTextAlignment(.center)
                    Button(tr("Відкрити налаштування","Open settings","Открыть настройки"),action:configure)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.padding(14)
    }
}
