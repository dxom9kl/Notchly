import Foundation
import JavaScriptCore

@main
struct MediaTests {
    static func main() {
        for own in ["ua.obriy.notch","ua.obriy.notch.preview2"] {
            precondition(!SourceSelection.canPlayMusic(own))
        }
        func ticks(_ cadence:PlaybackCadence) -> Int { cadence.interval.map { Int(3600 / $0) } ?? 0 }
        for flags in 0..<32 {
            var cadence = PlaybackCadence(visible:flags & 1 != 0,selected:flags & 2 != 0,playing:flags & 4 != 0,
                                           browser:flags & 8 != 0,saving:flags & 16 != 0)
            let active = ticks(cadence)
            precondition(active > 0 && cadence.tolerance > 0 && cadence.tolerance < cadence.interval!)
            cadence.suspended = true
            precondition(ticks(cadence) == 0)
            cadence.suspended = false
            precondition(ticks(cadence) == active)
            cadence.saving = true
            precondition(ticks(cadence) <= active)
        }
        let foreground = ticks(.init(visible:true))
        precondition(foreground == 4500 && ticks(.init()) == 900 && ticks(.init(saving:true)) == 480)
        precondition(ticks(.init(playing:true)) < foreground && ticks(.init(browser:true)) < foreground)
        let spotify = "com.spotify.client"
        let chrome = "com.google.Chrome"
        let music = "com.apple.Music"
        let safari = "com.apple.Safari"
        precondition(MusicPlayers.contains(music, name: "Музика", path: nil))
        precondition(MusicPlayers.contains(spotify, name: nil, path: nil))
        precondition(MusicPlayers.contains("org.example.tidal", name: "TIDAL", path: nil))
        precondition(MusicPlayers.contains("org.example.ytm", name: nil, path: "/Applications/YouTube Music.app"))
        for (id, name) in [(chrome, "Google Chrome"), (safari, "Safari"), ("com.apple.QuickTimePlayerX", "QuickTime Player"),
                           ("com.apple.garageband10", "GarageBand"), ("org.example.music", "Music Editor"),
                           ("org.example.chat", "Discord"), ("org.example.other", "Spotify Helper")] {
            precondition(!MusicPlayers.contains(id, name: name, path: "/Applications/\(name).app"))
        }
        var options = MediaOptions()
        options.playersOnly = true
        options.dock = .init(source:false,line:true,words:.beside)
        options.youtube = false
        precondition(!options.includes(chrome,browser:true,name:"YouTube Music",path:nil))
        precondition(!options.includes("org.example.other",browser:false,name:"Editor",path:nil))
        precondition(options.includes(spotify,browser:false,name:nil,path:nil))
        precondition(!options.allows(site:.music) && !options.hasSite)
        precondition(options.keepIdle(301,player:true,browser:false))
        precondition(!options.keepIdle(301,player:false,browser:true))
        precondition(!options.keepIdle(6,player:false,browser:false))
        options.keepPaused = false
        precondition(!options.keepIdle(301,player:true,browser:false))
        options.playersOnly = false
        precondition(!options.allows(site:.video) && options.allows(site:.music))
        let prefs = try! JSONDecoder().decode(MediaOptions.self,from:JSONEncoder().encode(options))
        precondition(prefs == options && prefs.dock.line && prefs.dock.words == .beside)
        var differing = options
        differing.dock.line.toggle()
        precondition(prefs.sameSources(as:differing))
        for music in [false,true] {
            var order = PlaybackOrder(music:music)
            precondition(!order.accepts(.shuffle(false)) && !order.accepts(.loop(.off)))
            order.shuffle = true
            order.loop = .off
            precondition(order.accepts(.shuffle(false)) && order.accepts(.loop(.all)))
            precondition(order.accepts(.loop(.one)) == music)
            precondition(order.shuffleKey == (music ? "pShE":"pShu"))
            precondition(order.loopKey == (music ? "pRpt":"pRep"))
        }
        var choice = SourceSelection()
        var display = MediaOptions()
        precondition(display.allows(chrome) && display.allows(site: .video) && display.allows(site: .unknown))
        display.set(chrome, enabled: false)
        precondition(!display.allows(AudioOutputs.normalize(chrome + ".helper")) && display.allows(safari))
        display.selectAll(false)
        display.set(spotify, enabled: true)
        precondition(display.allows(spotify) && !display.allows(music))
        display.selectAll(true)
        display.youtube = false
        precondition(!display.allows(site: .video) && !display.allows(site: .unknown))
        precondition(display.allows(site: .music) && display.allows(site: .other))
        display.youtubeMusic = false
        display.otherSites = false
        precondition(!display.hasSite && display.allows(music))
        precondition(AudioOutputs.normalize(chrome+".helper") == chrome)
        precondition(AudioOutputs.normalize("com.apple.WebKit.GPU") == safari)
        precondition(choice.choose(active:[],front:music,current:nil) == nil)
        precondition(choice.choose(active:[spotify],front:chrome,current:nil) == spotify)
        precondition(choice.choose(active:[spotify,chrome],front:spotify,current:spotify) == chrome)
        precondition(choice.choose(active:[spotify,chrome],front:spotify,current:chrome) == chrome)
        precondition(choice.choose(active:[spotify],front:chrome,current:chrome) == spotify)
        precondition(choice.choose(active:[music,safari],front:safari,current:spotify) == safari)
        precondition(choice.choose(active:[music],front:nil,current:safari) == music)
        precondition(choice.choose(active:[music,"another.app"],front:"another.app",current:music) == music)
        precondition(choice.choose(active:[],front:nil,current:music) == nil)
        // Conversations are not music.
        func client(_ bundle: String, plays: Bool = true, records: Bool = false) -> AudioOutputs.Client {
            .init(bundle: bundle, pid: 1, active: plays, recording: records)
        }
        precondition(SourceSelection.music([client(spotify), client(chrome + ".helper"), client("com.apple.finder")]) == [spotify, chrome])
        for app in ["com.hnc.Discord", "com.hnc.DiscordPTB", "com.hnc.Discord.helper.Renderer", "us.zoom.xos", "com.microsoft.teams2", "com.apple.FaceTime"] {
            precondition(SourceSelection.music([client(app), client(music)]) == [music])
        }
        let messenger = "ru.keepcoder.Telegram"
        precondition(SourceSelection.music([client(messenger)]) == [messenger])
        precondition(SourceSelection.music([client(messenger, records: true)]).isEmpty)
        // The microphone often belongs to another process of the same app.
        let meeting = [client(chrome), client(chrome + ".helper", plays: false, records: true)]
        precondition(SourceSelection.music(meeting).isEmpty)
        precondition(SourceSelection.music(meeting, watching: chrome) == [chrome])
        precondition(SourceSelection.music([client(safari, plays: false)]).isEmpty)
        let id = "aBcd3_Fg-56"
        for path in ["watch?v="+id+"&list=abc","shorts/"+id,"live/"+id,"embed/"+id] {
            precondition(YouTubeBridge.video("https://www.youtube.com/"+path)?.0 == id)
        }
        precondition(YouTubeBridge.video("https://music.youtube.com/watch?list=z&v="+id)?.1 == true)
        precondition(YouTubeBridge.video("https://www.youtube.com.example.org/watch?v="+id) == nil)
        precondition(YouTubeBridge.video("https://www.youtube.com/watch?v=wrong") == nil)
        precondition(YouTubeBridge.cleaned("(15) Song - YouTube Music") == "Song")
        precondition(YouTubeBridge.cleaned("Track - YouTube") == "Track")
        func tab(music: Bool, playing: Bool?) -> YouTubeTab {
            YouTubeTab(videoID: id, title: "Song", artist: "", thumbnail: nil, isMusic: music,
                       playing: playing, elapsed: 10, duration: 100)
        }
        let video = tab(music: false, playing: true)
        let song = tab(music: true, playing: true)
        do {
            var calls = 0
            var now = video
            let current = YouTubeBridge.TrackedTab(process: "browser:1", videoID: id, music: false, expires: .now + .seconds(8)) {
                calls += 1
                return now
            }
            var filters = MediaOptions()
            filters.youtube = false
            let expired = YouTubeBridge.TrackedTab(process: "browser:1", videoID: id, music: false,
                                                   expires: .now - .seconds(1), inspect: current.inspect)
            precondition(expired.current(process: "browser:1", previous: id, options: .init()) == nil)
            precondition(current.current(process: "browser:1", previous: id, options: filters) == nil)
            precondition(current.current(process: "browser:2", previous: id, options: .init()) == nil)
            precondition(current.current(process: "browser:1", previous: nil, options: .init()) == nil && calls == 0)
            let fresh = current.current(process: "browser:1", previous: id, options: .init())
            precondition(fresh?.tracked?.expires == current.expires && calls == 1)
            for invalid in [tab(music: false, playing: false), song, tab(music: false, playing: nil)] {
                now = invalid
                precondition(current.current(process: "browser:1", previous: id, options: .init()) == nil)
            }
        }
        var web = MediaOptions()
        web.youtube = false
        func select(_ tabs: [YouTubeTab]) -> YouTubeBridge.Reading {
            YouTubeBridge.select(tabs, options: web, music: \.isMusic) { item in
                precondition(web.allows(site: item.isMusic ? .music : .video), "Excluded tab inspected")
                return item
            }
        }
        guard case .hidden = select([video]) else { fatalError("YouTube leaked into browser audio") }
        guard case .other = select([]) else { fatalError("Another site disappeared") }
        guard case .video(let selected) = select([video, song]), selected.isMusic else { fatalError("Wrong site") }
        for state: Bool? in [nil, false] {
            guard case .hidden = select([video, tab(music: true, playing: state)]) else { fatalError("Ambiguous playback") }
        }
        // A page that has no video yet answers, and the search goes on. A browser without scripts ends it.
        do {
            let all = MediaOptions(), empty = tab(music: false, playing: nil), paused = tab(music: true, playing: false)
            var silent = empty
            silent.silent = true
            func first(_ tabs: [YouTubeTab], _ asked: inout Int) -> YouTubeTab? {
                let reading = YouTubeBridge.select(tabs, options: all, music: \.isMusic) { asked += 1; return $0 }
                if case .video(let tab) = reading { return tab } else { return nil }
            }
            var asked = 0
            precondition(first([empty, song], &asked)?.playing == true && asked == 2)
            precondition(first([empty, paused], &asked)?.playing == false && first([paused, empty], &asked)?.playing == false)
            precondition(first([empty], &asked)?.playing == nil)
            asked = 0
            precondition(first([silent, song], &asked)?.silent == true && asked == 1)
            precondition(first([paused, silent, song], &asked)?.silent == true)
        }
        web.youtubeMusic = false
        guard case .hidden = select([song, video]) else { fatalError("Both sites disabled") }
        web.youtube = true
        web.otherSites = false
        guard case .hidden = select([]) else { fatalError("Generic browser audio leaked") }
        guard case .video(let allowed) = select([song, video]), !allowed.isMusic else { fatalError("Wrong video") }
        let js = JSContext()!
        js.exceptionHandler = { _, e in fatalError(e?.toString() ?? "JS") }
        js.evaluateScript("""
        const location = { origin: 'https://music.youtube.com', pathname: '/watch', search: '?v=\(id)' };
        class URLSearchParams { get(key) { return '\(id)'; } }
        const media = { currentTime: 42, duration: 245, volume: 0.6, paused: false,
            play() { this.paused=false }, pause() { this.paused=true }};
        let last = '';
        const navigator = {mediaSession:{metadata:{title:'Test title',artist:'Test artist'}}};
        const document = {querySelector(s) {
            if (s.includes('button')) return {click(){last=s},getAttribute(){return null}};
            return media;
        }};
        const getComputedStyle = x => ({display:'block'});
        """)
        func invoke(_ action:String, _ seconds:Double = 0) -> String {
            js.evaluateScript(YouTubeBridge.javascript(id,action,seconds))!.toString()
        }
        precondition(invoke("read").contains("Test title"))
        precondition(js.evaluateScript(YouTubeBridge.javascript(id, "read", music: false))!.toString().isEmpty)
        precondition(js.evaluateScript(YouTubeBridge.javascript(id, "state", music: true))!.toString() == "playing")
        precondition(js.evaluateScript(YouTubeBridge.javascript(id, "toggle", music: false))!.toString().isEmpty)
        precondition(YouTubeBridge.javascript("bad", "toggle").isEmpty)
        precondition(invoke("state") == "playing")
        precondition(invoke("toggle") == "ok" && js.evaluateScript("media.paused")!.toBool())
        precondition(invoke("state") == "paused")
        precondition(invoke("toggle") == "ok" && !js.evaluateScript("media.paused")!.toBool())
        js.evaluateScript("media.muted = true")
        precondition(invoke("state") == "paused")
        js.evaluateScript("media.muted = false")
        precondition(invoke("next") == "ok" && js.evaluateScript("last.includes('ytp-next-button')")!.toBool())
        precondition(invoke("previous") == "ok" && js.evaluateScript("last.includes('ytp-prev-button')")!.toBool())
        precondition(invoke("seek", 68) == "ok" && js.evaluateScript("media.currentTime")!.toInt32() == 68)
        js.evaluateScript("location.origin = 'https://example.org'")
        precondition(invoke("read") == "")
        precondition(invoke("next") == "")
        print("PASS — source priority, calls, browser helper IDs, video URLs, titles, origin checks, simulated YouTube controls")
    }
}
