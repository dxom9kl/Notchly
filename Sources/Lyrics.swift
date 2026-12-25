import Foundation

/// The words of a song, line by line.
struct Lyrics: Equatable {
    struct Line: Equatable, Identifiable {
        let id: Int
        /// Seconds from the beginning of the song. Nil if nobody has written them down.
        let time: Double?
        /// Empty while only music plays.
        let text: String
    }
    let lines: [Line]
    var isTimed: Bool { lines.first?.time != nil }

    init(plain: String) {
        let rows = plain.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        lines = Self.tidy(rows.map { (nil, $0) })
    }

    /// The LRC format: `[01:02.50] words`. One line can have several times, and `[offset:…]` moves all of them.
    init(lrc: String) {
        var offset = 0.0, rows: [(time: Double?, text: String)] = []
        for row in lrc.split(whereSeparator: { $0.isNewline }) {
            if rows.count >= 3000 { break }
            var rest = Substring(row.trimmingCharacters(in: .whitespaces)), times: [Double] = []
            while times.count < 3000 - rows.count, rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<end]
                if let time = Self.seconds(tag) { times.append(time) }
                else if tag.lowercased().hasPrefix("offset:"), let shift = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)), shift.isFinite { offset = shift / 1000 }
                else if times.isEmpty { break }
                rest = rest[rest.index(after: end)...].drop { $0 == " " }
            }
            guard !times.isEmpty else { continue }
            // Some files also time every single word.
            let text = rest.replacingOccurrences(of: #"<\d+:\d+(\.\d+)?>\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            for time in times { rows.append((time, text)) }
        }
        lines = Self.tidy(rows.map { (max(0, $0.time! - offset), $0.text) }.sorted { $0.0! < $1.0! })
    }

    private static func seconds(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]), minutes >= 0, (0..<60).contains(seconds) else { return nil }
        return Double(minutes) * 60 + seconds
    }

    /// Without empty lines at both ends and without two of them in a row.
    private static func tidy(_ rows: [(Double?, String)]) -> [Line] {
        var kept: [(Double?, String)] = []
        for row in rows.prefix(3000) where !(row.1.isEmpty && kept.last?.1.isEmpty != false) { kept.append((row.0, String(row.1.prefix(300)))) }
        while kept.last?.1.isEmpty == true { kept.removeLast() }
        return kept.enumerated().map { Line(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    func caption(at time: Double, fallback: String) -> String {
        guard let i = index(at:time), !lines[i].text.isEmpty else { return fallback }
        return lines[i].text
    }

    /// The line that is sung at this moment. Nil before the first one.
    func index(at time: Double) -> Int? {
        guard time.isFinite, isTimed else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].time! <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }
}

/// A song as a player describes it.
struct Song: Hashable {
    var title: String
    var artist: String
    /// Zero if the player doesn't tell.
    var length = 0.0
    /// A video has its artist in the title and the name of a channel instead.
    var isVideo = false

    /// The names without everything that people add to them.
    var plain: Song {
        var name = title, singer = artist
        if isVideo {
            for ending in ["VEVO", " - Topic", " Official Channel", " Official"] where singer.hasSuffix(ending) { singer.removeLast(ending.count) }
            name = Self.cut(name, at: [" | ", " // "])
            if let dash = [" - ", " – ", " — "].compactMap({ name.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                singer = String(name[..<dash.lowerBound])
                name = String(name[dash.upperBound...])
            }
        }
        let extras = "official|video|audio|lyric|visuali[sz]er|remaster|version|edit|mix|live|explicit|clip|feat|ft\\.|prod|with |hd|hq|4k|mv|кліп|клип|текст|прем|наживо|аудіо|аудио|відео|видео"
        for pattern in [#"\s*[\(\[][^\)\]]*("# + extras + #")[^\)\]]*[\)\]]"#, #"\s+[-–—]\s+[^-–—]*(remaster|version|edit|mix|live|mono|stereo)[^-–—]*$"#, #"\s+(feat|ft)\.?\s.*$"#] {
            let shorter = name.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            // A title that consists only of such words is a title after all.
            if !Self.letters(shorter).isEmpty { name = shorter }
        }
        singer = Self.cut(singer, at: [", ", " & ", "; ", " feat", " ft.", " x ", " X "])
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"“”«»'"))
        return Song(title: name.trimmingCharacters(in: edges), artist: singer.trimmingCharacters(in: edges), length: length, isVideo: isVideo)
    }

    private static func cut(_ text: String, at marks: [String]) -> String {
        guard let place = marks.compactMap({ text.range(of: $0)?.lowerBound }).min(), place > text.startIndex else { return text }
        return String(text[..<place])
    }

    static func letters(_ text: String) -> String {
        String(text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// Whether two names mean the same, although one of them can be longer.
    static func alike(_ a: String, _ b: String) -> Bool {
        let a = letters(a), b = letters(b)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || min(a.count, b.count) >= 3 && (a.contains(b) || b.contains(a))
    }
}

/// LRCLIB is an open library of lyrics without accounts and keys: https://lrclib.net/docs
/// It gets to know the title, the artist and the length of a song, and only while somebody looks at its lyrics.
struct LyricsLibrary {
    enum Answer: Equatable { case words(Lyrics), instrumental, missing }
    enum Failure: Error { case busy }

    struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    var load: (URLRequest) async throws -> (Data, URLResponse) = { try await session.data(for: $0) }
    private static let session: URLSession = {
        let plain = URLSessionConfiguration.ephemeral
        plain.httpShouldSetCookies = false
        plain.urlCache = nil
        return URLSession(configuration: plain)
    }()

    func find(_ song: Song) async throws -> Answer {
        let plain = song.plain
        guard !Song.letters(plain.title).isEmpty else { return .missing }
        // The first question is for this very recording. The others find it under slightly different names.
        if !song.artist.isEmpty, (1...3600).contains(song.length) {
            let names = song.isVideo ? plain : song
            let exact = [("track_name", names.title), ("artist_name", names.artist), ("duration", String(Int(song.length.rounded())))]
            if let data = try await ask("get", exact), let record = try? JSONDecoder().decode(Record.self, from: data), let answer = Self.answer(record, for: song) { return answer }
        }
        var searches = [[("track_name", plain.title), ("artist_name", plain.artist)].filter { !$0.1.isEmpty }]
        if song.isVideo || plain.artist.isEmpty { searches.append([("q", [plain.artist, plain.title].filter { !$0.isEmpty }.joined(separator: " "))]) }
        for search in searches {
            // The library asks for short breaks between requests.
            try await Task.sleep(for: .milliseconds(250))
            guard let data = try await ask("search", search), let records = try? JSONDecoder().decode([Record].self, from: data) else { continue }
            if let best = Self.best(records, for: plain), let answer = Self.answer(best, for: song) { return answer }
        }
        return .missing
    }

    private func ask(_ what: String, _ values: [(String, String)]) async throws -> Data? {
        var address = URLComponents(string: "https://lrclib.net/api/" + what)!
        address.queryItems = values.map { URLQueryItem(name: $0.0, value: String($0.1.prefix(200))) }
        address.percentEncodedQuery = address.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: address.url!, timeoutInterval: 10)
        request.setValue("Notchly/" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"), forHTTPHeaderField: "User-Agent")
        let (data, reply) = try await load(request)
        switch (reply as? HTTPURLResponse)?.statusCode {
        case 200: return data.count < 6_000_000 ? data : nil
        case 429, 500, 502, 503: throw Failure.busy
        default: return nil
        }
    }

    /// How far the length of a record may be from the song before its times are wrong.
    static let slack = 3.0

    private static func distance(_ record: Record, _ song: Song) -> Double {
        guard song.length > 0, let length = record.duration, length > 0 else { return .infinity }
        return abs(length - song.length)
    }

    static func best(_ records: [Record], for song: Song) -> Record? {
        func rank(_ record: Record) -> Double {
            let away = distance(record, song)
            return (record.syncedLyrics != nil && away <= slack ? 0 : 1000) + min(away, 900)
        }
        return records.filter { record in
            Song.alike(record.trackName ?? "", song.title) && (song.artist.isEmpty || Song.alike(record.artistName ?? "", song.artist))
                && (record.instrumental == true || record.syncedLyrics != nil || record.plainLyrics != nil)
        }.min { rank($0) < rank($1) }
    }

    /// Lines follow the song only if both have the same length. Otherwise the words are still right, but not their times.
    static func answer(_ record: Record, for song: Song) -> Answer? {
        if record.instrumental == true { return .instrumental }
        if let synced = record.syncedLyrics, !synced.isEmpty {
            let lyrics = Lyrics(lrc: synced)
            if !lyrics.lines.isEmpty, distance(record, song) <= slack { return .words(lyrics) }
            if record.plainLyrics?.isEmpty != false, !lyrics.lines.isEmpty { return .words(Lyrics(plain: lyrics.lines.map(\.text).joined(separator: "\n"))) }
        }
        guard let text = record.plainLyrics, !text.isEmpty else { return nil }
        let lyrics = Lyrics(plain: text)
        return lyrics.lines.isEmpty ? nil : .words(lyrics)
    }
}
