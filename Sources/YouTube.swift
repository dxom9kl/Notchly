import AppKit

struct YouTubeTab {
    var videoID: String
    var title: String
    var artist: String
    var thumbnail: URL?
    var isMusic: Bool
    var playing: Bool?
    var elapsed: Double
    var duration: Double
    /// Retain only the active tab reference for a cheap play/pause check on the media queue.
    var probe: (() -> Bool?)?
    var tracked: YouTubeBridge.TrackedTab?
    /// The browser runs no scripts for Notchly. A page that only has no video yet does answer.
    var silent = false
}

// All calls run on the media queue, addressed to an existing PID. No browser
// settings are changed. A regular tab title is usable without script execution.
enum YouTubeBridge {
    enum Reading {
        case hidden, other, video(YouTubeTab)
    }
    private typealias AE = NSAppleEventDescriptor
    // Avoid retrying a refused browser command on each playback tick.
    private static let nextScriptCheck = NSCache<NSString, NSDate>()
    private struct Candidate {
        let videoID: String
        let isMusic: Bool
        let tab: AE
        let window: AE
        let visible: Bool
    }
    private struct Details: Decodable {
        let title, artist: String
        let playing: Bool
        let elapsed, duration: Double
    }

    private static func code(_ key: String) -> OSType {
        key.utf8.reduce(OSType(0)) { ($0 << 8) | OSType($1) }
    }
    private static func spec(_ want: String, _ form: String, _ selection: AE, in container: AE?) -> AE {
        let fields = AE.record()
        fields.setDescriptor(AE(typeCode: code(want)), forKeyword: code("want"))
        fields.setDescriptor(AE(enumCode: code(form)), forKeyword: code("form"))
        fields.setDescriptor(selection, forKeyword: code("seld"))
        fields.setDescriptor(container ?? .null(), forKeyword: code("from"))
        return fields.coerce(toDescriptorType: code("obj ")) ?? fields
    }
    private static func all(_ kind: String, in container: AE? = nil) -> AE {
        var ordinal = code("all ")
        let selection = AE(descriptorType: code("abso"), bytes: &ordinal, length: 4)!
        return spec(kind, "indx", selection, in: container)
    }
    private static func property(_ key: String, of container: AE) -> AE {
        spec("prop", "prop", AE(typeCode: code(key)), in: container)
    }
    private static func list(_ descriptor: AE?) -> [AE] {
        guard let descriptor else { return [] }
        if descriptor.descriptorType != code("list") { return [descriptor] }
        return (0..<descriptor.numberOfItems).compactMap { descriptor.atIndex($0 + 1) }
    }

    private struct Browser {
        let target: AE
        let process: NSString
        let chrome: Bool
        let tabCode: String
        let urlCode: String
        init?(_ id: String) {
            guard id == "com.google.Chrome" || id == "com.apple.Safari",
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated })
            else { return nil }
            target = AE(processIdentifier: app.processIdentifier)
            process = "\(id):\(app.processIdentifier)" as NSString
            chrome = id == "com.google.Chrome"
            tabCode = chrome ? "CrTb" : "bTab"
            urlCode = chrome ? "URL " : "pURL"
        }

        func send(_ suite: String, _ operation: String, _ direct: AE, _ extra: (String, AE)? = nil) throws -> AE? {
            let event = AE(eventClass: code(suite), eventID: code(operation), targetDescriptor: target, returnID: -1, transactionID: 0)
            event.setParam(direct, forKeyword: code("----"))
            if let (key, value) = extra { event.setParam(value, forKeyword: code(key)) }
            let reply = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 1.3)
            if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(number))
            }
            return reply.paramDescriptor(forKeyword: code("----"))
        }

        func get(_ object: AE) throws -> AE? { try send("core", "getd", object) }
        func evaluate(_ expression: String, in tab: AE) throws -> String? {
            if let time = nextScriptCheck.object(forKey: process), time.timeIntervalSinceNow > 0 { return nil }
            let script = AE(string: expression)
            do {
                if chrome { return try send("CrSu", "ExJa", tab, ("JvSc", script))?.stringValue }
                return try send("sfri", "dojs", script, ("dcnm", tab))?.stringValue
            } catch {
                // A page that is only busy gets another chance soon.
                let code = (error as NSError).code
                if code != -1728 {
                    nextScriptCheck.setObject(NSDate(timeIntervalSinceNow: code == -1712 ? 4 : 60), forKey: process)
                }
                throw error
            }
        }

        func tabs(previous: String?, filtering: Bool = false) throws -> [Candidate] {
            var result: [Candidate] = []
            var unknown = false
            let windows = list(try get(all("cwin")))
            for (windowIndex, ref) in windows.enumerated() {
                let window = ref.descriptorType == code("obj ") ? ref :
                    spec("cwin", "indx", AE(int32: Int32(windowIndex + 1)), in: nil)
                if chrome {
                    guard (try? get(property("mode", of: window))?.stringValue) == "normal" else {
                        unknown = true
                        continue
                    }
                }
                // Only retain YouTube video IDs, never the URLs, titles, or
                // contents of unrelated tabs. Titles are fetched separately.
                guard let urls = try? get(property(urlCode, of: all(tabCode, in: window))) else {
                    unknown = true
                    continue
                }
                let locations = list(urls)
                var activeIndex: Int32?
                for (offset, item) in locations.enumerated() {
                    guard let raw = item.stringValue, let (id, music) = video(raw) else { continue }
                    let index = Int32(offset + 1)
                    let tab = spec(tabCode, "indx", AE(int32:index), in: window)
                    if activeIndex == nil {
                        let marker = chrome ? property("acTI", of: window) : property("pidx", of: property("cTab", of: window))
                        activeIndex = (try? get(marker)?.int32Value) ?? 0
                    }
                    result.append(Candidate(videoID: id, isMusic: music, tab: tab, window: window, visible: activeIndex == index))
                }
            }
            // Never confuse an inaccessible browser window with a known non-YouTube site.
            if filtering, result.isEmpty, unknown || windows.isEmpty {
                throw NSError(domain: NSOSStatusErrorDomain, code: -1728)
            }
            // Stable ordering favors the frontmost window when tabs tie.
            func priority(_ tab: Candidate) -> Int { (tab.visible ? 2 : 0) + (tab.videoID == previous ? 1 : 0) }
            return result.sorted { priority($0) > priority($1) }
        }
    }

    static func video(_ raw: String) -> (String, Bool)? {
        guard let url = URLComponents(string: raw), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), ["www.youtube.com","m.youtube.com","music.youtube.com","youtube.com"].contains(host),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        let parts = url.path.split(separator: "/")
        let id: String?
        if parts == ["watch"] {
            id = url.queryItems?.first(where: { $0.name == "v" })?.value
        } else if parts.count == 2, ["shorts", "live", "embed"].contains(String(parts[0])) {
            id = String(parts[1])
        } else { return nil }
        guard let id, id.utf8.count == 11,
              id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45 })
        else { return nil }
        return (id, host == "music.youtube.com")
    }

    static func cleaned(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^\(\d+\)\s+"#, with: "", options: .regularExpression)
        for suffix in [" - YouTube Music", " - YouTube", " – YouTube Music", " – YouTube"] where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
            break
        }
        return String(text.prefix(512))
    }

    // Only the validated eleven-character ID, whitelisted action and finite
    // numeric position are interpolated. Re-check the URL after any tab reorder.
    static func javascript(_ id: String, _ operation: String, _ seconds: Double = 0, music: Bool? = nil) -> String {
        guard video("https://youtube.com/watch?v=" + id)?.0 == id else { return "" }
        let checkSite = music.map { "if ((location.origin === 'https://music.youtube.com') !== \($0)) return '';" } ?? ""
        let body: String
        switch operation {
        case "state":
            body = "return !v.paused && !v.ended && !v.muted && v.volume > 0 ? 'playing' : 'paused';"
        case "read":
            body = #"""
            const m = navigator.mediaSession?.metadata;
            const label = s => document.querySelector(s)?.textContent?.trim() || '';
            const title = m?.title || label('ytmusic-player-bar .title, ytd-watch-metadata h1');
            const artist = m?.artist || label('ytmusic-player-bar .byline a, ytd-watch-metadata #owner #channel-name a');
            return JSON.stringify({title:title.slice(0,512), artist:artist.slice(0,256),
                playing:!v.paused && !v.ended && !v.muted && v.volume > 0,
                duration:Number.isFinite(v.duration) ? v.duration : 0, elapsed:v.currentTime || 0});
            """#
        case "toggle": body = "if (v.paused || v.ended) v.play(); else v.pause(); return 'ok';"
        case "seek":
            guard seconds.isFinite, seconds >= 0 else { return "" }
            body = "if (!Number.isFinite(v.duration)) return ''; v.currentTime = Math.min(v.duration, \(seconds)); return 'ok';"
        case "next", "previous":
            let key = operation == "next" ? "next" : "prev"
            body = """
            const control = document.querySelector('ytmusic-player-bar .\(operation)-button, #movie_player .ytp-\(key)-button');
            if (!control || control.disabled || control.getAttribute('aria-disabled') === 'true' || getComputedStyle(control).display === 'none') return '';
            control.click(); return 'ok';
            """
        default: return ""
        }
        return """
        (() => {
          if (!['https://www.youtube.com','https://music.youtube.com','https://m.youtube.com','https://youtube.com'].includes(location.origin)) return '';
          \(checkSite)
          const id = location.pathname.startsWith('/watch') ? new URLSearchParams(location.search).get('v') : location.pathname.split('/')[2];
          if (id !== '\(id)') return '';
          const v = document.querySelector('#movie_player video, #movie_player audio, ytmusic-player video, video.html5-main-video');
          if (!v) return '';
          \(body)
        })()
        """
    }

    /// Short lease on one verified player. Refreshing it never extends the
    /// lease, so newly opened tabs still get a regular chance to take over.
    struct TrackedTab {
        let process: String
        let videoID: String
        let music: Bool
        let expires: ContinuousClock.Instant
        let inspect: () -> YouTubeTab?

        func current(process: String, previous: String?, options: MediaOptions) -> YouTubeTab? {
            guard ContinuousClock.now < expires, process == self.process, previous == videoID,
                  options.allows(site: music ? .music : .video),
                  var tab = inspect(), tab.playing == true, tab.videoID == videoID, tab.isMusic == music else { return nil }
            tab.tracked = self
            return tab
        }
    }

    static func read(browserID: String, previousID: String?, options: MediaOptions, tracked: TrackedTab? = nil) throws -> Reading {
        guard let browser = Browser(browserID) else { return .hidden }
        if let tab = tracked?.current(process: browser.process as String, previous: previousID, options: options) {
            return .video(tab)
        }
        let candidates = try browser.tabs(previous: previousID, filtering: options.filtersSites)
        return select(candidates, options: options, music: \.isMusic) { candidate in
            guard var tab = inspect(candidate, in: browser) else { return nil }
            if candidates.count == 1, tab.playing == true, tab.probe != nil {
                tab.tracked = TrackedTab(process: browser.process as String, videoID: candidate.videoID,
                                         music: candidate.isMusic, expires: .now + .seconds(8)) {
                    // A positional window reference may now point at another window.
                    if browser.chrome, (try? browser.get(property("mode", of: candidate.window))?.stringValue) != "normal" { return nil }
                    return inspect(candidate, in: browser, requireScript: true)
                }
            }
            return tab
        }
    }

    /// Apply site choices before fetching any title, thumbnail or playback state.
    static func select<T>(_ candidates: [T], options: MediaOptions, music: KeyPath<T, Bool>,
                          inspect: (T) -> YouTubeTab?) -> Reading {
        if candidates.isEmpty { return options.otherSites ? .other : .hidden }
        let permitted = candidates.filter { options.allows(site: $0[keyPath: music] ? .music : .video) }
        let ambiguous = permitted.count != candidates.count
        // A tab that can't be asked may be the one that plays. A page without a video never is.
        func rank(_ tab: YouTubeTab) -> Int { tab.silent ? 2 : tab.playing == nil ? 0 : 1 }
        var fallback: YouTubeTab?
        for candidate in permitted.prefix(12) {
            guard let tab = inspect(candidate) else { continue }
            if tab.playing == true { return .video(tab) }
            if fallback.map({ rank($0) < rank(tab) }) ?? true { fallback = tab }
            // Script execution is unavailable. Avoid reading every inactive tab title.
            if tab.silent { break }
        }
        if ambiguous { return .hidden }
        if let fallback { return .video(fallback) }
        return options.filtersSites ? .hidden : .other
    }

    private static func inspect(_ candidate: Candidate, in browser: Browser, requireScript: Bool = false) -> YouTubeTab? {
        let id = candidate.videoID
        let raw = try? browser.evaluate(javascript(id, "read", music: candidate.isMusic), in: candidate.tab)
        let details = raw.flatMap { try? JSONDecoder().decode(Details.self, from: Data($0.utf8)) }
        if requireScript && details == nil { return nil }
        let title: String
        if let details, !details.title.isEmpty {
            title = details.title
        } else {
            guard let current = try? browser.get(property(browser.urlCode, of: candidate.tab))?.stringValue,
                  let verified = video(current), verified.0 == id, verified.1 == candidate.isMusic else { return nil }
            title = cleaned((try? browser.get(property("pnam", of: candidate.tab))?.stringValue) ?? "")
        }
        var tab = YouTubeTab(videoID:id, title:title.isEmpty ? (candidate.isMusic ? "YouTube Music" : "YouTube") : title,
                             artist:details?.artist ?? "", thumbnail:URL(string:"https://i.ytimg.com/vi/\(id)/hqdefault.jpg"),
                             isMusic:candidate.isMusic, playing:details?.playing,
                             elapsed:max(0,details?.elapsed ?? 0), duration:max(0,details?.duration ?? 0))
        tab.silent = raw == nil
        if details != nil {
            let check = javascript(id, "state", music: candidate.isMusic)
            tab.probe = {
                guard let state = try? browser.evaluate(check, in: candidate.tab) else { return nil }
                switch state {
                case "playing": return true
                case "paused": return false
                default: return nil
                }
            }
        }
        return tab
    }

    static func control(browserID: String, videoID: String, music: Bool, command: String, seconds: Double) -> Bool {
        guard let browser = Browser(browserID), let tabs = try? browser.tabs(previous: videoID) else { return false }
        let matches = tabs.filter { $0.videoID == videoID && $0.isMusic == music }
        guard matches.count == 1, let match = matches.first else { return false }
        let script = javascript(match.videoID, command, seconds, music: music)
        guard !script.isEmpty else { return false }
        return (try? browser.evaluate(script, in: match.tab)) == "ok"
    }
}
