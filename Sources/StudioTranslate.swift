import SwiftUI
import Translation
import NaturalLanguage

enum StudioLanguages {
    static let codes = ["en","uk","ru","de","fr","es","pt","it","pl","ja","ko","zh-Hans","zh-Hant","ar","tr",
                        "hi","id","vi","th","nl","sv","da","fi","cs","ro","el","he","hu","no","bg"]
    static func name(_ code:String) -> String {
        AppLanguage.current.locale.localizedString(forIdentifier:code)?.localizedCapitalized ?? code
    }
    static var unavailable:String {
        tr("Перевір мовні пакети або вибери іншу мову.","Check installed languages or choose another language.",
           "Проверь языковые пакеты или выбери другой язык.")
    }
}

@available(macOS 15.0,*)
struct StudioAppleTranslation:View {
    let lines:[String]
    let target:String
    @Binding var translating:Bool
    var done:([String]?,String?)->Void
    @State private var config:TranslationSession.Configuration?
    var body:some View {
        Button {
            translating = true
            let language = Locale.Language(identifier:target)
            Task { @MainActor in
                let text = String(lines.joined(separator:" ").prefix(2500))
                if let detected = NLLanguageRecognizer.dominantLanguage(for:text)?.rawValue,detected == target {
                    translating = false;done(lines,nil);return
                }
                let status = try? await LanguageAvailability().status(for:text,to:language)
                guard status != .unsupported else {
                    translating = false;done(nil,StudioLanguages.unavailable);return
                }
                if var previous = config,previous.target == language {
                    previous.invalidate();config = previous
                } else { config = .init(source:nil,target:language) }
            }
        } label:{ Label(tr("Перекласти","Translate","Перевести"),systemImage:"character.bubble") }
            .translationTask(config) { session in
                do {
                    let requests = lines.enumerated().map { TranslationSession.Request(sourceText:$0.element,clientIdentifier:String($0.offset)) }
                    let responses = try await session.translations(from:requests)
                    guard !Task.isCancelled else { return }
                    var result = lines
                    for (i,response) in responses.enumerated() {
                        let index = response.clientIdentifier.flatMap(Int.init) ?? i
                        if result.indices.contains(index) { result[index] = response.targetText }
                    }
                    if responses.count != lines.count { throw StudioFailure.input }
                    translating = false;done(result,nil)
                } catch {
                    translating = false
                    if !Task.isCancelled { done(nil,StudioLanguages.unavailable) }
                }
            }
    }
}

/// API-key entry is local to this view. Only an explicit Cloud Translation
/// action submits text. No image, file name, codes, or document metadata.
enum StudioCloudTranslation {
    struct Result:Decodable {
        struct Body:Decodable {
            struct Block:Decodable { let translatedText:String }
            let translations:[Block]
        }
        let data:Body
    }
    static func request(_ q:[String],target:String,key:String) throws -> URLRequest {
        guard !q.isEmpty,q.count <= 100,q.reduce(0,{ $0+$1.count }) <= 12000,
              StudioLanguages.codes.contains(target),!key.isEmpty else { throw StudioFailure.input }
        let code = target == "zh-Hans" ? "zh-CN":target == "zh-Hant" ? "zh-TW":target
        var request = URLRequest(url:URL(string:"https://translation.googleapis.com/language/translate/v2")!,
                                 cachePolicy:.reloadIgnoringLocalAndRemoteCacheData,timeoutInterval:24)
        request.httpMethod = "POST"
        request.setValue(key,forHTTPHeaderField:"X-Goog-Api-Key")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject:["q":q,"target":code,"format":"text"])
        return request
    }
    static func translate(_ lines:[String],target:String,key:String) async throws -> [String] {
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        var translated:[String] = []
        for start in stride(from:0,to:lines.count,by:64) {
            try Task.checkCancellation()
            let batch = Array(lines.dropFirst(start).prefix(64))
            let (bytes,response) = try await session.data(for:request(batch,target:target,key:key))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StudioFailure.input }
            let result = try JSONDecoder().decode(Result.self,from:bytes)
            guard result.data.translations.count == batch.count else { throw StudioFailure.input }
            translated += result.data.translations.map(\.translatedText)
        }
        return translated
    }
}
