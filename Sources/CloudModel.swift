import Foundation
import UniformTypeIdentifiers

enum CloudHost:String,Codable,CaseIterable,Identifiable,Sendable {
    case imgbb,drive,s3
    var id:Self { self }
    var name:String {
        switch self {
        case .imgbb:"ImgBB"
        case .drive:"Google Drive"
        case .s3:"S3"
        }
    }
    var symbol:String {
        switch self {
        case .imgbb:"photo"
        case .drive:"externaldrive"
        case .s3:"cylinder.split.1x2"
        }
    }
    func accepts(_ type:CloudMedia) -> Bool { self != .imgbb || type == .png }
}

enum CloudMedia:String,Codable,Sendable {
    case png,gif,mp4
    var mime:String {
        switch self {
        case .png:"image/png"
        case .gif:"image/gif"
        case .mp4:"video/mp4"
        }
    }
}

struct CloudOptions:Codable,Equatable,Sendable {
    var active = false
    var host = CloudHost.drive
    var bottom = false
    var folder = "Notchly"
    var lifetime = 0
    var endpoint = ""
    var region = "us-east-1"
    var bucket = ""
    var base = ""
    var prefix = "notchly/{yyyy}/{MM}"
    var publicRead = false
    var virtualHost = false
    var remember = false
    var log = true
    static let key = "studio.delivery.options.1"
    static func read(_ data:Data?) -> Self {
        guard let data,data.count < 40_000,let value = try? JSONDecoder().decode(Self.self,from:data) else { return .init() }
        return value
    }
    var visibility:String {
        switch host {
        case .imgbb:return tr("Кожен, хто має посилання","Anyone with the link","Все, у кого есть ссылка")
        case .drive:return tr("Без публічного доступу від Notchly","No public sharing added by Notchly","Notchly не открывает публичный доступ")
        case .s3:
            if publicRead { return tr("Запит публічного читання","Request public read access","Запрос публичного чтения") }
            return tr("Доступ визначає політика бакета","Bucket policy controls access","Доступ зависит от политики бакета")
        }
    }
    var destination:String {
        switch host {
        case .imgbb:"i.ibb.co"
        case .drive:"Google Drive / "+folder
        case .s3:(endpoint.isEmpty ? "s3."+region+".amazonaws.com":endpoint)+" / "+bucket
        }
    }
}

/// Sensitive values are never part of a settings export, history entry or
/// request error. They stay in memory unless the user chooses Keychain.
struct CloudAuth:Codable,Equatable,Sendable {
    var imageKey = ""
    var clientID = ""
    var clientSecret = ""
    var refresh = ""
    var directoryID = ""
    var directoryName = ""
    var access = ""
    var secret = ""
    var session = ""
    // Bind credentials to their selected service to prevent silent reuse
    // if a configuration edit points at a different server.
    var service = ""

    mutating func signOut() {
        refresh = "";directoryID = "";directoryName = ""
    }
    mutating func clearS3() {
        access = "";secret = "";session = "";service = ""
    }
}

struct CloudPayload:Sendable {
    let file:URL
    let type:CloudMedia
    let size:Int64
    let name:String
    let created:Date
    init(_ file:URL,type:CloudMedia,name:String? = nil,created:Date = .now) throws {
        guard file.isFileURL,file.pathExtension.lowercased() == type.rawValue,
              let info = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile == true,info.isSymbolicLink != true,let size = info.fileSize,size>0 else { throw CloudError.file }
        self.file = file;self.type = type;self.size = Int64(size)
        self.created = created
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX");date.dateFormat = "yyyyMMdd-HHmmss"
        let fallback = "Notchly-"+date.string(from:created)+"-"+UUID().uuidString.lowercased().prefix(8)
        let stem = name ?? String(fallback)
        guard CloudPath.segment(stem),stem.utf8.count <= 180 else { throw CloudError.file }
        self.name = stem+"."+type.rawValue
    }
    var length:String { ByteCountFormatter.string(fromByteCount:size,countStyle:.file) }
}

struct CloudResult:Sendable {
    var url:URL
    var auth:CloudAuth
}

struct CloudLog:Equatable,Codable,Identifiable,Sendable {
    let id:UUID
    let date:Date
    let host:CloudHost
    let name:String
    let size:Int64
    let link:URL
    static let key = "studio.delivery.log.1"
    static func load(_ data:Data?) -> [Self] {
        guard let data,data.count < 1_000_000,let entries = try? JSONDecoder().decode([Self].self,from:data) else { return [] }
        return Array(entries.filter { CloudPath.https($0.link) }.prefix(50))
    }
}

enum CloudError:LocalizedError,Equatable {
    case file,media,format,setup,credentials,server(Int),reply,offline,timeout,account,denied,storage,changed
    var errorDescription:String? {
        switch self {
        case .file:tr("Перевір файл перед надсиланням.","Check the file before uploading.","Проверь файл перед отправкой.")
        case .media:tr("ImgBB приймає лише зображення.","Use Drive or S3 for video.","Для видео выбери Drive или S3.")
        case .format:tr("Файл перевищує обмеження сервісу.","File too large for this service.","Файл превышает ограничение сервиса.")
        case .setup:tr("Перевір адресу, назву папки та налаштування.","Check the service address, folder and settings.","Проверь адрес сервиса, папку и настройки.")
        case .credentials:tr("Введи дані доступу для цього сервісу.","Add credentials for this destination.","Укажи данные доступа для этого сервиса.")
        case .account:tr("Увійди в Google Drive знову.","Reconnect Google Drive.","Подключи Google Drive заново.")
        case .denied:tr("Немає доступу до цієї папки або бакета.","Access to this folder or bucket was denied.","Нет доступа к этой папке или бакету.")
        case .storage:tr("Не вдалося оновити В’язку ключів.","Keychain could not be updated.","Не удалось обновить Связку ключей.")
        case .reply:tr("Некоректна відповідь сервісу.","Invalid service response.","Некорректный ответ сервиса.")
        case .offline:tr("Немає з’єднання.","Network unavailable.","Нет соединения.")
        case .timeout:tr("Час очікування вичерпано.","Request timed out.","Истекло время ожидания.")
        case .changed:tr("Налаштування змінилися. Перевір одержувача.","Settings changed. Review the destination.","Настройки изменились. Проверь получателя.")
        case .server(let code):
            code == 429 ? tr("Забагато запитів. Спробуй пізніше.","Too many requests. Try again later.","Слишком много запросов. Попробуй позже.") :
            tr("Сервіс повернув помилку","Service error","Ошибка сервиса")+" · HTTP \(code)"
        }
    }
}

enum CloudPath {
    static func segment(_ value:String) -> Bool {
        !value.isEmpty && value != "." && value != ".." &&
        value.rangeOfCharacter(from:.controlCharacters.union(.init(charactersIn:"\\/"))) == nil
    }
    static func https(_ url:URL) -> Bool {
        url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty && url.user == nil && url.password == nil &&
        url.fragment == nil && (url.port == nil || (1...65535).contains(url.port ?? 0))
    }
    static func encoded(_ s:String) -> String {
        let table = Array("0123456789ABCDEF".utf8)
        var result = [UInt8]()
        for c in s.utf8 {
            switch c {
            case 48...57,65...90,97...122,45,46,95,126:result.append(c)
            default:result += [37,table[Int(c)>>4],table[Int(c)&15]]
            }
        }
        return String(decoding:result,as:UTF8.self)
    }
    static func query(_ values:[(String,String)]) -> String {
        values.map { encoded($0.0)+"="+encoded($0.1) }.joined(separator:"&")
    }
    static func token(_ id:String) -> Bool {
        !id.isEmpty && id.utf8.count < 4096 && id.utf8.allSatisfy { (33...126).contains($0) }
    }
}
