import Foundation

struct QuickCommand: Equatable, Identifiable, Sendable {
    let name: String
    let key: UUID?
    var id: String { key?.uuidString ?? name }
    var valid:Bool {
        !name.isEmpty && name.utf8.count <= 512 && !name.hasPrefix("-")
          && !name.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
    }
    static func read(_ raw:String) -> [Self] {
        var rows:[Self] = [],seen = Set<String>()
        for line in raw.split(whereSeparator:{ $0.isNewline }) {
            let value = line.trimmingCharacters(in:.whitespaces)
            var name = value
            var key:UUID?
            if value.hasSuffix(")"), let marker = value.range(of:" (",options:.backwards),
               let uuid = UUID(uuidString:String(value[marker.upperBound...].dropLast())) {
                key = uuid
                name = String(value[..<marker.lowerBound])
            } else if let tab = value.lastIndex(of:"\t"),let uuid = UUID(uuidString:String(value[value.index(after:tab)...])) {
                key = uuid
                name = String(value[..<tab])
            }
            let row = Self(name:name,key:key)
            if row.valid && seen.insert(row.id).inserted { rows.append(row) }
            if rows.count == 4096 { break }
        }
        return rows
    }
    var runArguments:[String]? { valid ? ["run",id] : nil }
}

enum DockSearch {
    static let urls = ["DuckDuckGo":"https://duckduckgo.com/","Google":"https://www.google.com/search",
                       "Bing":"https://www.bing.com/search","YouTube":"https://www.youtube.com/results"]
    static func query(_ text:String,engine:String) -> URL? {
        let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let base = urls[engine],var parts = URLComponents(string:base),
              !value.isEmpty, value.utf8.count <= 4096 else { return nil }
        parts.queryItems = [.init(name:engine == "YouTube" ? "search_query":"q",value:value)]
        // Form decoders treat a literal + as a space (important for C++ and sums).
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return parts.url
    }

    static func link(_ raw:String) -> URL? {
        let input = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 8192, !input.hasPrefix("/"),
              !input.contains("\\"), !input.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { return nil }
        if let scheme = URLComponents(string:input)?.scheme?.lowercased(), !["https","http"].contains(scheme) {
            // Permit an explicit host:port, never a non-web scheme.
            let port = input.dropFirst(scheme.count+1).prefix(while:{ $0 != "/" })
            guard scheme.contains(".") || scheme == "localhost", UInt16(port) != nil else { return nil }
        }
        guard let url = URL(string:input.contains("://") ? input:"https://"+input),
              ["https","http"].contains(url.scheme?.lowercased()),url.user == nil,url.password == nil,
              let host = url.host, !host.isEmpty, !host.contains("%") else { return nil }
        return url
    }
}

struct EmojiList {
    static let tones = ["","🏻","🏼","🏽","🏾","🏿"]
    private static let hands = Set("👍👎👊🙏🙌👋✌👌👏💪👇👉🫶🤟🤙🫰👈👆🤞")
    static let base = Array("😀😃😄😁😆😅😂🤣🥲☺️😊😇🙂🙃😉😌😍🥰😘😋😛🤪🧐🤓😎🥳😏😒😞😔😢😭😡🤬🤯😳🥵🥶🤔🤫🤗🫡🫠😴🤖👻🐹🐶🐱🦊🐼🐯🐸🐣🦋🐠🌿🌼🌹🌈🌞🌙⭐️✨💫🌊🔥⚡️❄️❤️💛💚💙💜🖤🤍🩷💖💯✅❌🚀🎯🍎☕️🎮💻📷🎵🧠💡👍👎👊🙏🙌🤝👋✌️👌👏💪👇👉👀🫶🛠️📌⚠️📎🔔❓👨‍👩‍👧‍👦👩‍👧👨‍👦👩‍👩‍👧‍👦👨‍👨‍👧‍👦👩‍💻👨‍💻🧑‍💻🧑‍🚀👩‍🎨🏳️‍🌈🏳️‍⚧️🇺🇦🇪🇺➜⇧↩⌥⌘⌃⇥")
    static let terms:[Character:String] = [
        "😀":"smile happy усмішка радість улыбка радость", "😃":"smile happy усмішка улыбка", "😄":"smile happy усмішка улыбка",
        "😁":"smile grin усмішка улыбка", "😆":"laugh сміх смех", "😅":"sweat phew піт ух пот",
        "😂":"laugh lol смех сміх", "🤣":"laugh rofl сміх смех", "🥲":"tear смуток слеза",
        "☺️":"smile усмішка улыбка", "😊":"smile blush усмішка улыбка", "😇":"angel ангел",
        "🙂":"smile усмішка улыбка", "🙃":"upside down догори", "😉":"wink підморгнути подмигнуть",
        "😌":"calm спокій спокойствие", "😍":"love heart любов любовь", "🥰":"love heart любов любовь",
        "😘":"kiss поцілунок поцелуй", "😋":"yum смачно вкусно", "😛":"tongue язик язык",
        "🤪":"crazy дурник сумасшедший", "🧐":"monocle монокль", "🤓":"nerd розумник умник",
        "😎":"cool sunglasses круто окуляри очки", "🥳":"party birthday свято день народження праздник", "😏":"smirk хитрий хитрый",
        "😒":"bored нудно скучно", "😞":"sad сум грусть", "😔":"sad сум грусть",
        "😢":"cry sad плач сум грусть", "😭":"cry sob плач рыдать", "😡":"angry злий злость",
        "🤬":"angry swear лайка злость", "🤯":"mind blown шок", "😳":"shock blush шок",
        "🥵":"hot спека жара", "🥶":"cold мороз холод", "🤔":"think думати думать",
        "🤫":"quiet тихо", "🤗":"hug обійми объятия", "🫡":"salute честь",
        "🫠":"melt тану таю", "😴":"sleep сон спати спать", "🤖":"robot робот",
        "👻":"ghost привид призрак", "🐹":"hamster nova хомяк хом’як хомяк", "🐶":"dog собака пес песик",
        "🐱":"cat кот кіт кошка кішка", "🦊":"fox лисиця лиса", "🐼":"panda панда",
        "🐯":"tiger тигр", "🐸":"frog жаба лягушка", "🐣":"chick курча цыплёнок",
        "🦋":"butterfly метелик бабочка", "🐠":"fish риба рыба", "🌿":"plant leaf рослина растение",
        "🌼":"flower квітка цветок", "🌹":"rose flower троянда роза", "🌈":"rainbow веселка радуга",
        "🌞":"sun сонце солнце", "🌙":"moon night місяць ніч луна ночь", "⭐️":"star зірка звезда",
        "✨":"sparkles блиск блеск", "💫":"star зірка звезда", "🌊":"sea wave море хвиля волна",
        "🔥":"fire hot огонь вогонь", "⚡️":"lightning fast блискавка молния", "❄️":"snow winter сніг зима снег",
        "❤️":"love heart любовь сердце серце кохання", "💛":"heart love серце сердце", "💚":"heart love серце сердце",
        "💙":"heart love серце сердце", "💜":"heart love серце сердце", "🖤":"heart серце сердце",
        "🤍":"heart серце сердце", "🩷":"heart love серце сердце", "💖":"heart love серце сердце",
        "💯":"hundred сто", "✅":"done yes check готово галочка", "❌":"no cross ні нет",
        "🚀":"rocket launch ракета", "🎯":"target goal ціль цель", "🍎":"apple яблуко яблоко",
        "☕️":"coffee tea кава чай кофе", "🎮":"game гра игра", "💻":"laptop computer ноутбук комп’ютер",
        "📷":"camera photo камера фото", "🎵":"music музыка музика", "🧠":"brain мозок мозг",
        "💡":"idea lamp ідея идея", "👍":"like yes ok класс клас лайк так да", "👎":"dislike no ні нет",
        "👊":"fist кулак", "🙏":"please thanks pray спасибо дякую", "🙌":"hooray ура",
        "🤝":"deal handshake угода сделка", "👋":"hello hi bye привіт привет", "✌️":"peace мир",
        "👌":"ok ок добре", "👏":"clap bravo оплески аплодисменты", "💪":"strong сила",
        "👇":"down вниз", "👉":"right вправо", "👀":"look eyes очі глаза",
        "🫶":"love сердце серце", "🛠️":"tools fix інструменти инструменты", "📌":"pin закріпити закрепить",
        "⚠️":"warning увага внимание", "📎":"attach clip скріпка скрепка", "🔔":"bell reminder дзвінок звонок",
        "❓":"question питання вопрос", "👨‍👩‍👧‍👦":"family семья сім’я", "🇺🇦":"ukraine україна украина",
        "🇪🇺":"europe європа европа"
    ]
    static func color(_ emoji:Character,tone:Int) -> Character {
        guard tones.indices.contains(tone),tone != 0 else { return emoji }
        let text = String(emoji).replacingOccurrences(of:"\u{FE0F}",with:"")
        guard let char = text.first,hands.contains(char),let value = (text+tones[tone]).first else { return emoji }
        return value
    }
    static func choices(_ search:String, recent:[String], tone:Int) -> [Character] {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let first:[Character] = term.isEmpty ? recent.filter { $0.count == 1 }.compactMap(\.first):[]
        let selected = base.filter { char in
            term.isEmpty || String(char) == term || String(color(char,tone:tone)) == term
            || terms[char]?.localizedCaseInsensitiveContains(term) == true
            || char.unicodeScalars.contains { $0.properties.name?.localizedCaseInsensitiveContains(term) == true }
        }
        var seen = Set<Character>()
        return (first + selected.map { color($0,tone:tone) }).filter { seen.insert($0).inserted }
    }
    static func adding(_ value:Character,to recent:[String]) -> [String] {
        [String(value)]+recent.filter { $0.count == 1 && $0 != String(value) }.prefix(15)
    }
}
