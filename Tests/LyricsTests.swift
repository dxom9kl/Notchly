import Foundation

/// Reads made-up lyrics and asks a made-up library.
@main
struct LyricsTests {
    static func main() async throws {
        // Times, several of them for one line, a shift, timed words, pauses and tags that are no words.
        let lyrics = Lyrics(lrc: """
        [ar: Indigo Valley]
        [offset:500]

        [00:12.00] The lights go out
        [00:15.50][01:15.50]We count the stars
        [00:19.00]
        [00:20.00]
        [01:02.25] <01:02.25> One <01:02.90> by one
        [01:80.00] not a time
        words without a time
        [02:00.00]
        """)
        precondition(lyrics.isTimed)
        precondition(lyrics.lines.map(\.text) == ["The lights go out", "We count the stars", "", "One by one", "We count the stars"])
        precondition(lyrics.lines.map { $0.time! } == [11.5, 15, 18.5, 61.75, 75])
        precondition(lyrics.lines.map(\.id) == [0, 1, 2, 3, 4])
        precondition(lyrics.index(at: 3) == nil && lyrics.index(at: 11.5) == 0 && lyrics.index(at: 14.9) == 0)
        precondition(lyrics.index(at: 15) == 1 && lyrics.index(at: 60) == 2 && lyrics.index(at: 500) == 4)
        let plain = Lyrics(plain: "\n\nFirst\n\n\nSecond \n\n")
        precondition(!plain.isTimed && plain.lines.map(\.text) == ["First", "", "Second"] && plain.index(at: 5) == nil)
        precondition(Lyrics(lrc: "nothing here").lines.isEmpty && Lyrics(lrc: "").lines.isEmpty)

        precondition(lyrics.caption(at:11.499,fallback:"artist") == "artist")
        precondition(lyrics.caption(at:11.5,fallback:"artist") == lyrics.lines[0].text)
        precondition(lyrics.caption(at:20,fallback:"artist") == "artist")
        precondition(lyrics.caption(at:Double.nan,fallback:"artist") == "artist")
        precondition(plain.caption(at:1,fallback:"artist") == "artist")
        precondition(Lyrics(lrc:"[offset:inf]\r\n[00:01.0]A\r\n[00:12.0]B").lines.first?.time == 1)
        precondition(Lyrics(lrc:String(repeating:"[00:01]",count:5000)+"A").lines.count == 3000)
        // Names without what players and channels add.
        func names(_ title: String, _ artist: String, video: Bool = false) -> [String] {
            let song = Song(title: title, artist: artist, isVideo: video).plain
            return [song.title, song.artist]
        }
        precondition(names("Night Sky - Remastered 2011", "Indigo Valley, Mia") == ["Night Sky", "Indigo Valley"])
        precondition(names("Night Sky (feat. Mia) [Live]", "Indigo Valley & Friends") == ["Night Sky", "Indigo Valley"])
        precondition(names("Night Sky (Part Two)", "Indigo Valley") == ["Night Sky (Part Two)", "Indigo Valley"])
        precondition(names("Indigo Valley - Night Sky [Official Music Video]", "IndigoValleyVEVO", video: true) == ["Night Sky", "Indigo Valley"])
        precondition(names("Indigo Valley – «Нічне небо» (Офіційний кліп) | Прем’єра", "Канал", video: true) == ["Нічне небо", "Indigo Valley"])
        precondition(names("Night Sky", "Indigo Valley - Topic", video: true) == ["Night Sky", "Indigo Valley"])
        precondition(names("Live", "Remix") == ["Live", "Remix"] && names("(Official Video)", "X")[0] == "(Official Video)")
        precondition(Song.alike("Beyoncé", "BEYONCE") && Song.alike("Night Sky", "Night Sky (Deluxe)") && !Song.alike("Up", "Upside") && !Song.alike("", "x"))

        // Among several records the one with the same length wins, because only its times are right.
        typealias Record = LyricsLibrary.Record
        let song = Song(title: "Night Sky", artist: "Indigo Valley", length: 214)
        func record(_ length: Double, _ title: String = "Night Sky", _ artist: String = "Indigo Valley", synced: String? = "[00:01.00] words", plain: String? = "words") -> Record {
            Record(trackName: title, artistName: artist, duration: length, plainLyrics: plain, syncedLyrics: synced)
        }
        let records = [record(180), record(214, synced: nil), record(214, "Other"), record(214, "Night Sky", "Somebody"), record(215.4), record(217.9)]
        precondition(LyricsLibrary.best(records, for: song)?.duration == 215.4)
        precondition(LyricsLibrary.best([records[2], records[3]], for: song) == nil)
        func timed(_ answer: LyricsLibrary.Answer?) -> Bool? { if case .words(let lyrics) = answer { return lyrics.isTimed }; return nil }
        precondition(timed(LyricsLibrary.answer(record(215), for: song)) == true && timed(LyricsLibrary.answer(record(180), for: song)) == false)
        precondition(timed(LyricsLibrary.answer(record(180, plain: nil), for: song)) == false)
        precondition(LyricsLibrary.answer(Record(instrumental: true), for: song) == .instrumental && LyricsLibrary.answer(Record(), for: song) == nil)

        // What the library is asked, in which order, and what it doesn't get to know.
        final class Log: @unchecked Sendable { var asked: [URLRequest] = [] }
        func library(_ log: Log, _ replies: [(Int, String)]) -> LyricsLibrary {
            LyricsLibrary { request in
                log.asked.append(request)
                let (status, text) = replies[min(log.asked.count, replies.count) - 1]
                return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }
        let found = #"{"trackName":"Night Sky","artistName":"Indigo Valley","duration":214,"instrumental":false,"plainLyrics":"words","syncedLyrics":"[00:01.00] words"}"#
        var log = Log()
        var answer = try await library(log, [(200, found)]).find(song)
        precondition(timed(answer) == true && log.asked.count == 1)
        precondition(log.asked[0].url!.absoluteString == "https://lrclib.net/api/get?track_name=Night%20Sky&artist_name=Indigo%20Valley&duration=214")
        precondition(log.asked[0].value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Notchly/") == true && log.asked[0].httpBody == nil)

        log = Log()
        answer = try await library(log, [(404, "{}"), (200, "[" + found + "]")]).find(Song(title: "Rock + Roll & Me (Live)", artist: "Indigo Valley", length: 214))
        precondition(answer == .missing && log.asked.count == 2)
        precondition(log.asked[1].url!.absoluteString == "https://lrclib.net/api/search?track_name=Rock%20%2B%20Roll%20%26%20Me&artist_name=Indigo%20Valley")

        log = Log()
        answer = try await library(log, [(404, "{}"), (200, "[]"), (200, "[" + found + "]")]).find(Song(title: "Indigo Valley - Night Sky (Official Video)", artist: "Channel", length: 260, isVideo: true))
        precondition(timed(answer) == false && log.asked.count == 3 && log.asked[2].url!.query == "q=Indigo%20Valley%20Night%20Sky")

        log = Log()
        answer = try await library(log, [(200, "[]")]).find(Song(title: "tab", artist: ""))
        precondition(answer == .missing && log.asked.allSatisfy { !$0.url!.absoluteString.contains("/get") })
        do {
            _ = try await library(Log(), [(429, "")]).find(song)
            preconditionFailure("A busy library is no answer")
        } catch LyricsLibrary.Failure.busy {}
        print("PASS — timed and plain lyrics, names of songs and videos, the right recording, questions to the library")
    }
}
