import SwiftUI

struct CloudPreferences:View {
    @ObservedObject var desk:CloudDesk
    @State private var forgetting = false
    private func selection<T>(_ key:WritableKeyPath<CloudOptions,T>) -> Binding<T> {
        Binding(get:{ desk.options[keyPath:key] },set:{ value in desk.change { $0[keyPath:key] = value } })
    }
    private func field(_ key:WritableKeyPath<CloudOptions,String>) -> Binding<String> {
        .init(get:{ desk.options[keyPath:key] },set:{ next in
            desk.change { $0[keyPath:key] = String(next.prefix(480)).trimmingCharacters(in:.newlines) }
        })
    }
    private func group<V:View>(@ViewBuilder _ content:()->V) -> some View {
        VStack(alignment:.leading,spacing:12,content:content)
            .frame(maxWidth:.infinity,alignment:.leading).padding(15)
            .background(.primary.opacity(0.037),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(.primary.opacity(0.07)))
    }
    private func row<Control:View>(_ name:String,_ caption:String? = nil,@ViewBuilder control:()->Control) -> some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(size:13,weight:.medium))
                if let caption {
                    Text(caption).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer(minLength:5)
            control()
        }
    }
    private func toggle(_ name:String,_ binding:Binding<Bool>,_ caption:String? = nil) -> some View {
        row(name,caption) { Toggle(name,isOn:binding).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
    private func entry(_ label:String,_ hint:String,_ text:Binding<String>,secret:Bool = false) -> some View {
        HStack(spacing:12) {
            Text(label).font(.callout).frame(width:154,alignment:.leading)
            if secret { SecureField(hint,text:text).accessibilityLabel(label) }
            else { TextField(hint,text:text).accessibilityLabel(label) }
        }.textFieldStyle(.roundedBorder)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            group {
                toggle(tr("Надсилання з редактора","Upload from the editor","Отправка из редактора"),selection(\.active),
                       tr("Щоразу перевіряй готову копію перед надсиланням. Оригінал і шари залишаються на Mac.",
                          "Review each export before sending. Originals and project layers stay on your Mac.",
                          "Перед отправкой проверяй готовую копию. Исходник и слои остаются на Mac."))
                if desk.active {
                    Divider()
                    Picker("",selection:selection(\.host)) {
                        ForEach(CloudHost.allCases) { host in
                            Text(host.name).tag(host)
                        }
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                }
            }
            if desk.active {
                group {
                    if desk.unlocked {
                        credentials.disabled(desk.connecting || desk.phase == .sending)
                    } else {
                        row(tr("Дані доступу","Credentials","Данные доступа"),
                            tr("Відкрий збережені дані на цьому Mac.","Unlock saved credentials on this Mac.","Открой сохранённые данные на этом Mac.")) {
                            Button(tr("Відкрити","Unlock","Открыть"),action:desk.unlock)
                        }
                    }
                    if let message = desk.message {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                    Divider()
                    let open = desk.options.host == .imgbb || (desk.options.host == .s3 && desk.options.publicRead)
                    Label(desk.options.visibility,systemImage:open ? "globe":"lock.shield")
                        .font(.callout).foregroundStyle(open ? Color.orange:Color.secondary)
                }
                preferences
                if desk.options.log && !desk.entries.isEmpty { journal }
            } else {
                Text(tr("Збереження, копіювання та історія працюють без підключення.",
                        "Save, copy and history work without an account.",
                        "Сохранение, копирование и история работают без подключения."))
                    .foregroundStyle(.secondary).font(.callout)
            }
        }
    }
    @ViewBuilder var credentials:some View {
        switch desk.options.host {
        case .imgbb:
            entry("ImgBB API key","••••••••",$desk.auth.imageKey,secret:true)
            row(tr("Термін зберігання","Expiration","Срок хранения"),
                tr("PNG до 32 МБ. Для відео вибери S3 або Google Drive.",
                   "PNG up to 32 MB. Select Drive or S3 for video.",
                   "PNG до 32 МБ. Для видео выбери S3 или Google Drive.")) {
                Picker("",selection:selection(\.lifetime)) {
                    Text(tr("Без обмеження","No expiry","Без ограничения")).tag(0)
                    Text(tr("10 хвилин","10 minutes","10 минут")).tag(600)
                    Text(tr("1 година","1 hour","1 час")).tag(3600)
                    Text(tr("1 день","1 day","1 день")).tag(86400)
                    Text(tr("7 днів","7 days","7 дней")).tag(604800)
                }.fixedSize().labelsHidden()
            }
            HStack {
                Link(tr("Отримати ключ","Get an API key","Получить ключ"),destination:URL(string:"https://api.imgbb.com/")!)
                Spacer()
                use
            }
        case .s3:s3
        case .drive:drive
        }
    }
    private var use:some View {
        Button(tr("Застосувати","Apply","Применить")) { desk.useCredentials() }.buttonStyle(.borderedProminent)
    }

    @ViewBuilder private var drive:some View {
        entry(tr("Папка","Folder","Папка"),"Notchly",field(\.folder))
        if desk.signedIn {
            row(tr("Підключено до Drive","Drive connected","Drive подключён")) {
                Button(tr("Вийти","Sign out","Выйти")) { desk.signOut() }
            }
        } else {
            entry("Client ID","…apps.googleusercontent.com",$desk.auth.clientID)
            entry("Client secret",tr("За потреби","If required","Если нужен"),$desk.auth.clientSecret,secret:true)
            row(tr("Власний клієнт OAuth","Your OAuth client","Свой клиент OAuth"),
                tr("Вибери Desktop app і ввімкни Drive API. Доступ лише до створених або вибраних для застосунку файлів.",
                   "Select Desktop app and enable the Drive API. Access is limited to files created by or shared with this app.",
                   "Выбери Desktop app и включи Drive API. Доступ только к файлам, созданным приложением или переданным ему.")) {
                Button(tr("Увійти у Google","Sign in with Google","Войти через Google"),action:desk.signIn)
                    .buttonStyle(.borderedProminent).disabled(!CloudDrive.validClient(desk.auth.clientID))
            }
        }
    }
    @ViewBuilder private var s3:some View {
        entry(tr("Сервіс","Endpoint","Сервис"),"https://s3.…",field(\.endpoint))
        entry(tr("Регіон","Region","Регион"),"us-east-1",field(\.region))
        entry(tr("Бакет","Bucket","Бакет"),"media",field(\.bucket))
        toggle(tr("Бакет у домені","Bucket in hostname","Бакет в домене"),selection(\.virtualHost),
               tr("Вимкни для адрес на кшталт /bucket/object.","Turn off for /bucket/object URLs.","Выключи для адрес вида /bucket/object."))
        entry(tr("База посилань","Link base URL","База ссылок"),"https://cdn.…",field(\.base))
        entry(tr("Префікс","Path prefix","Префикс"),"{yyyy}/{MM}/{dd}",field(\.prefix))
        toggle(tr("Запитувати публічне читання","Request public read access","Запрашивать публичное чтение"),
               selection(\.publicRead),"x-amz-acl  ·  public-read")
        Divider()
        entry("Access Key ID","••••••••",$desk.auth.access,secret:true)
        entry("Secret Access Key","••••••••",$desk.auth.secret,secret:true)
        entry("Session Token",tr("За потреби","Optional","Необязательно"),$desk.auth.session,secret:true)
        HStack {
            Text(tr("Зміна сервісу скидає введені ключі.","Changing the destination clears the keys.",
                    "При смене хранилища введённые ключи сбрасываются.")).font(.callout).foregroundStyle(.secondary)
            Spacer()
            use
        }
    }
    private var preferences:some View {
        group {
            if desk.connecting {
                row(tr("Заверши вхід у браузері","Finish sign-in in your browser","Заверши вход в браузере")) {
                    Button(tr("Скасувати","Cancel"),action:desk.cancelLogin)
                }
                Divider()
            }
            toggle(tr("Зберігати у В’язці ключів","Store credentials in Keychain","Хранить в Связке ключей"),
                   Binding(get:{ desk.options.remember },set:{ on in
                        if !on { forgetting = true }
                        else { desk.change { $0.remember = true } }
                   }),
                   tr("Вимкнено — дані діють тільки до виходу із застосунку.",
                      "When off, credentials last until you quit the app.",
                      "При выключенном переключателе данные действуют до выхода из приложения."))
            .confirmationDialog(tr("Вилучити дані надсилання Notchly з В’язки ключів?",
                                   "Remove Notchly upload credentials from Keychain?",
                                   "Удалить данные отправки Notchly из Связки ключей?"),isPresented:$forgetting) {
                Button(tr("Вилучити","Remove","Удалить"),role:.destructive) { desk.change { $0.remember = false } }
            }
            Divider()
            row(tr("Де показувати стан","Upload status","Где показывать статус")) {
                Picker("",selection:selection(\.bottom)) {
                    Text(tr("Зверху","Top","Сверху")).tag(false)
                    Text(tr("Знизу","Bottom","Снизу")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:168)
            }
            Divider()
            toggle(tr("Пам’ятати посилання","Keep link history","Сохранять ссылки"),selection(\.log),
                   tr("До 50 посилань на цьому Mac. Вимкнення очищає список.",
                      "Up to 50 links on this Mac. Turning this off clears the list.",
                      "До 50 ссылок на этом Mac. Выключение очищает список."))
        }
    }
    private var journal:some View {
        group {
            row(tr("Надіслані файли","Uploaded files","Отправленные файлы"),
                tr("Очищення журналу не видаляє файли із сервісу.",
                   "Clearing history leaves remote files in place.",
                   "Очистка журнала оставляет файлы на сервере.")) {
                Button(tr("Очистити","Clear","Очистить"),action:desk.clearLog)
            }
            ForEach(desk.entries) { row in
                Divider()
                HStack(spacing:10) {
                    Image(systemName:row.host.symbol).foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:3) {
                        Text(row.name).lineLimit(1)
                        Text(row.host.name+"   ·   "+row.date.formatted(date:.abbreviated,time:.shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { desk.writeLink(row.link.absoluteString) } label:{ Image(systemName:"link") }
                        .help(tr("Копіювати посилання","Copy link","Копировать ссылку"))
                    Link(destination:row.link) { Image(systemName:"arrow.up.right.square") }
                }
            }
        }
    }
}
