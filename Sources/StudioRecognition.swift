import AppKit
import Vision
import Darwin

enum StudioPrivacy:String,Codable,CaseIterable,Identifiable {
    case contact,finance,document,network,confidential,text,face,person,code
    var id:Self { self }
    var title:String {
        switch self {
        case .contact:tr("Контакти","Contacts","Контакты")
        case .finance:tr("Платіжні дані","Payment details","Платёжные данные")
        case .document:tr("Документи","Documents","Документы")
        case .network:tr("Мережеві адреси","Network addresses","Сетевые адреса")
        case .confidential:tr("Приватні поля","Private fields","Личные поля")
        case .text:tr("Увесь текст","All text","Весь текст")
        case .face:tr("Обличчя","Faces","Лица")
        case .person:tr("Люди","People","Люди")
        case .code:tr("QR-коди","QR codes","QR-коды")
        }
    }
    static let normal:Set<Self> = [.contact,.finance,.document,.network,.confidential,.face,.code]
    static let patterns:[Self:NSRegularExpression] = {
        let values:[Self:String] = [
            .contact:#"[^\s@]+@[^\s@]+\.[^\s@]+|(?:\+?\d[() .-]*){8,15}(?!\d)"#,
            .finance:#"(?:\d[ -]?){13,19}|(?:\b[A-Z]{2}\d{2}[A-Z\d ]{11,32}\b)|\b(?:IBAN|SWIFT|CVV|CVC)\b"#,
            .document:#"\b(?:passport|паспорт|документ|driver.s license|ssn|іпн|инн|tax id)\b|\b\d{3}-\d\d-\d{4}\b"#,
            .network:#"\b(?:\d{1,3}\.){3}\d{1,3}\b|(?:[a-f\d]{2}:){5}[a-f\d]{2}|(?:[a-f\d]{1,4}:){4,7}[a-f\d:]+|https?://"#,
            .confidential:#"\b(?:password|passcode|пароль|пін|пин|secret|token|api[ _-]?key|recovery code|access key)\b"#
        ]
        return values.compactMapValues { try? NSRegularExpression(pattern:$0,options:.caseInsensitive) }
    }()
    static func matches(_ text:String,selected:Set<Self>) -> Bool {
        guard !text.isEmpty else { return false }
        if selected.contains(.text) { return true }
        let range = NSRange(text.startIndex...,in:text)
        return selected.contains { patterns[$0]?.firstMatch(in:text,range:range) != nil }
    }
}

struct StudioReading:Codable,Equatable {
    struct Code:Codable,Equatable,Identifiable {
        var id = UUID()
        let value:String
        let box:CGRect
        var url:URL? {
            guard let url = URL(string:value),["https","http"].contains(url.scheme?.lowercased() ?? ""),
                  url.user == nil,url.password == nil,url.host?.isEmpty == false else { return nil }
            return url
        }
    }
    struct Line:Codable,Equatable,Identifiable {
        var id = UUID()
        var text:String
        var box:CGRect
        var words:[CGRect] = []
        var shade:UInt32 = 0xffffff
    }
    var lines:[Line] = []
    var codes:[Code] = []
    var faces:[CGRect] = []
    var bodies:[CGRect] = []
    var text:String { lines.map(\.text).joined(separator:"\n") }
    var combined:String { (lines.map(\.text)+codes.map(\.value)).joined(separator:"\n") }
    var empty:Bool { lines.isEmpty && codes.isEmpty && faces.isEmpty && bodies.isEmpty }

    func markers(_ page:StudioPage) -> [StudioMarkerLine] {
        let matrix = page.map.inverse
        return lines.map { line in
            .init(box:line.box.applying(matrix),words:line.words.map { $0.applying(matrix) })
        }
    }
    func covers(_ filters:Set<StudioPrivacy>,page:StudioPage) -> [StudioLayer] {
        var boxes = lines.filter { StudioPrivacy.matches($0.text,selected:filters) }.map(\.box)
        if filters.contains(.code) { boxes += codes.map(\.box) }
        if filters.contains(.face) { boxes += faces }
        if filters.contains(.person) { boxes += bodies }
        let map = page.map
        var result = [StudioLayer]()
        for box in boxes.sorted(by: { $0.width*$0.height > $1.width*$1.height }) {
            let margin = max(3,min(14,box.height*0.17))
            let b = box.insetBy(dx:-margin,dy:-margin).applying(map.inverse).integral.intersection(page.crop)
            guard !b.isNull,!b.isEmpty,!result.contains(where:{ $0.box.contains(b) }) else { continue }
            result.append(.init(.redact,b))
        }
        return result
    }
    func labels(_ strings:[String],page:StudioPage) -> [StudioLayer] {
        guard strings.count == lines.count else { return [] }
        let map = page.map
        return zip(lines,strings).compactMap { line,translated in
            let text = translated.trimmingCharacters(in:.whitespacesAndNewlines)
            let b = line.box.insetBy(dx:-3,dy:-2).intersection(map.art)
            guard !text.isEmpty,!b.isNull,!b.isEmpty else { return nil }
            let center = map.source(.init(x:b.midX,y:b.midY))
            var layer = StudioLayer(.text,.init(x:center.x-b.width/2,y:center.y-b.height/2,width:b.width,height:b.height))
            layer.text = String(text.prefix(12000))
            layer.style.textFill = true
            layer.style.corner = 0
            layer.style.fillColor = line.shade
            layer.style.color = StudioRaster.ink(on:line.shade)
            layer.style.bold = false
            layer.style.fontSize = min(1024,max(4,min(b.height*0.63,(b.width-2)/max(1,CGFloat(text.count)*0.61))))
            layer.angle = -CGFloat(page.turns)*CGFloat.pi/2
            layer.style.alignment = .center
            layer.translated = true
            layer.unmirrorX = page.flipX
            layer.unmirrorY = page.flipY
            return layer
        }
    }
    static func pixels(_ rect:CGRect,_ dimensions:CGSize) -> CGRect {
        .init(x:rect.minX*dimensions.width,y:(1-rect.maxY)*dimensions.height,
              width:rect.width*dimensions.width,height:rect.height*dimensions.height)
    }
}

/// Results belong to one revision of one open document. An explicit retry
/// always runs Vision, even if the user chose the same accuracy again.
struct StudioReadKey:Equatable {
    let revision:Int
    let fast:Bool
    let privateAreas:Bool
    let languages = Locale.preferredLanguages
}

enum StudioVision {
    static let flag = "--studio-vision"
    nonisolated static func analyze(_ image:CGImage,privateAreas:Bool,fast:Bool) -> StudioReading {
        autoreleasepool {
            var result = StudioReading()
            let size = image.studioSize
            func convert(_ box:CGRect) -> CGRect { StudioReading.pixels(box,size).intersection(image.studioBounds) }
            let reader = VNRecognizeTextRequest()
            reader.recognitionLevel = fast ? .fast:.accurate
            reader.usesLanguageCorrection = !fast
            reader.automaticallyDetectsLanguage = true
            let languages = (try? reader.supportedRecognitionLanguages()) ?? []
            var chosen = [String]()
            for locale in Locale.preferredLanguages+["uk-UA","ru-RU","en-US"] {
                let prefix = String(locale.prefix(2))
                if let found = languages.first(where:{ $0 == locale }) ?? languages.first(where:{ $0.hasPrefix(prefix) }),
                   !chosen.contains(found) { chosen.append(found) }
            }
            if !chosen.isEmpty { reader.recognitionLanguages = Array(chosen.prefix(6)) }
            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.qr,.microQR]
            let handler = VNImageRequestHandler(cgImage:image,orientation:.up)
            do { try handler.perform([reader,codes]) }
            catch { try? handler.perform([reader]);try? handler.perform([codes]) }
            for observation in (reader.results ?? []).prefix(3000) {
                guard let top = observation.topCandidates(1).first,!top.string.isEmpty else { continue }
                let box = convert(observation.boundingBox)
                guard !box.isEmpty else { continue }
                var words = [CGRect]()
                if !fast {
                    top.string.enumerateSubstrings(in:top.string.startIndex...,options:[.byWords,.substringNotRequired]) { _,range,_,stop in
                        if words.count >= 180 { stop = true;return }
                        if let word = try? top.boundingBox(for:range) {
                            let area = convert(word.boundingBox)
                            if !area.isNull,!area.isEmpty { words.append(area) }
                        }
                    }
                }
                let sample = CGPoint(x:max(0,box.minX-2),y:box.midY)
                let shade = StudioRaster.sample(image,at:sample) ?? 0xffffff
                result.lines.append(.init(text:String(top.string.prefix(16384)),box:box,words:words,shade:shade))
            }
            for item in (codes.results ?? []).prefix(256) {
                let area = convert(item.boundingBox)
                guard !area.isEmpty,let value = item.payloadStringValue,!value.isEmpty else { continue }
                result.codes.append(.init(value:String(value.prefix(8192)),box:area))
            }
            if privateAreas {
                let faces = VNDetectFaceRectanglesRequest(),humans = VNDetectHumanRectanglesRequest()
                humans.upperBodyOnly = false
                try? handler.perform([faces,humans])
                result.faces = (faces.results ?? []).map { convert($0.boundingBox) }.filter { !$0.isEmpty }
                result.bodies = (humans.results ?? []).map { convert($0.boundingBox) }.filter { !$0.isEmpty }
            }
            return result
        }
    }
    static func scan(_ image:CGImage,privateAreas:Bool = false,fast:Bool = false) async throws -> StudioReading {
        let command = Bundle.main.executableURL
        let job = Task.detached(priority:.userInitiated) {
            guard let command,let bytes = StudioFormat.png.encode(image) else { throw StudioFailure.render }
            let task = Process(),input = Pipe(),output = Pipe()
            task.executableURL = command
            task.qualityOfService = .userInitiated
            task.arguments = [flag,privateAreas ? "areas":"text",fast ? "fast":"normal"]
            task.standardInput = input
            task.standardOutput = output
            task.standardError = FileHandle.nullDevice
            try task.run()
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+(fast ? 50:165)) { if task.isRunning { task.terminate() } }
            return try await withTaskCancellationHandler {
                let writer = input.fileHandleForWriting
                _ = fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
                do { try writer.write(contentsOf:bytes);try writer.close() }
                catch { try? writer.close();if task.isRunning { task.terminate() };throw error }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                try Task.checkCancellation()
                guard task.terminationStatus == 0 else { throw StudioFailure.input }
                return try JSONDecoder().decode(StudioReading.self,from:data)
            } onCancel:{
                if task.isRunning { task.terminate() }
            }
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel:{ job.cancel() }
    }
    static func run() -> Never {
        let reply = VisionReply.open()
        guard let image = StudioRaster.image(FileHandle.standardInput.readDataToEndOfFile()) else { exit(1) }
        let args = CommandLine.arguments
        Task.detached(priority:.userInitiated) {
            let reading = analyze(image,privateAreas:args.contains("areas"),fast:args.contains("fast"))
            do {
                try reply.write(contentsOf:JSONEncoder().encode(reading))
                exit(0)
            } catch { exit(1) }
        }
        dispatchMain()
    }
}
