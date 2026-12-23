import Foundation

@main
struct SessionsTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_798_027_300), folder = SessionFolder(url: FileManager.default.temporaryDirectory.appendingPathComponent("SessionsTests-\(UUID().uuidString)"))
        defer { folder.close() }
        func note(_ state: String, _ extra: String = "", id: String = "b7f0e2a4", since: Double = 1_798_027_265, seen: Double = 1_798_027_290) -> String {
            #"{"id":"\#(id)","folder":"/Users/me/code/notchly","state":"\#(state)"\#(extra),"app":"com.mitchellh.ghostty","terminal":"ghostty","since":\#(since),"seen":\#(seen)}"#
        }
        func read(_ text: String) -> ClaudeSession? { ClaudeSession.read(Data(text.utf8)) }

        // What the plugin writes, as its own test shows it.
        let done = read(note("done", #","took":134"#))!
        precondition(done.id == "b7f0e2a4" && done.project == "notchly" && done.state == .done && done.took == 134 && done.need == nil)
        precondition(done.app == "com.mitchellh.ghostty" && done.since == Date(timeIntervalSince1970: 1_798_027_265) && !done.isBusy)
        precondition(read(note("waiting", #","waiting_for":"permission prompt""#))?.need == .permission)
        precondition(read(note("waiting", #","waiting_for":"input needed""#))?.need == .answer)
        precondition(read(note("waiting", #","waiting_for":"worker request""#))?.need == .other && read(note("waiting"))?.need == .other)
        precondition(read(note("working", #","waiting_for":"input needed","took":5"#)).map { $0.need == nil && $0.took == nil && $0.isBusy } == true)
        // Anything else is not a session.
        for broken in [note("sleeping"), note("done", id: "../../x"), note("done").replacingOccurrences(of: "/Users/me", with: "Users/me"),
                       note("done").replacingOccurrences(of: #""since":1798027265"#, with: #""since":"soon""#), "[]", "{", ""] {
            precondition(read(broken) == nil)
        }
        precondition(read(note("done", #","took":-3"#))?.took == nil)

        // Only a well-formed app can be brought forward. Without one the terminal tells which it is.
        precondition(ClaudeSession.app(bundle: "com.apple.Terminal", terminal: "ghostty") == "com.apple.Terminal")
        precondition(ClaudeSession.app(bundle: nil, terminal: "iTerm.app") == "com.googlecode.iterm2")
        precondition(ClaudeSession.app(bundle: "com.example.app; rm -rf ~", terminal: "Apple_Terminal") == "com.apple.Terminal")
        precondition(ClaudeSession.app(bundle: "Terminal", terminal: nil) == nil && ClaudeSession.app(bundle: "", terminal: "tmux") == nil)
        precondition(read(note("done").replacingOccurrences(of: #""app":"com.mitchellh.ghostty","#, with: ""))?.app == "com.mitchellh.ghostty")

        // A session that hasn't said for three minutes that it is there is gone.
        precondition(done.isAlive(at: now) && done.isAlive(at: done.seen + 170) && !done.isAlive(at: done.seen + 190))

        // The folder: busy sessions first, then the latest change. Leftovers go away after a while.
        try folder.open()
        func put(_ name: String, _ text: String, changed: Date = now) throws {
            let file = folder.url.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: file.path)
        }
        try put("a.json", note("done", id: "a", since: 1_798_027_200))
        try put("b.json", note("working", id: "b", since: 1_798_027_100))
        try put("c.json", note("idle", id: "c", since: 1_798_027_250))
        try put("d.json", note("waiting", #","waiting_for":"permission prompt""#, id: "d", since: 1_798_027_280))
        try put("e.json", note("working", id: "e", seen: 1_798_027_000), changed: now - 300)
        try put("f.json", note("working", id: "f", seen: 1_798_026_000), changed: now - 1300)
        try put("g.json.7C1F", "{\"id\":", changed: now - 20)
        try put("h.json.9A0E", "{\"id\":", changed: now - 900)
        try put("i.json", "not a session", changed: now - 900)
        precondition(folder.sessions(at: now).map(\.id) == ["d", "b", "c", "a"])
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()
        precondition(left == ["a.json", "b.json", "c.json", "d.json", "e.json", "g.json.7C1F"])
        precondition(SessionFolder(url: folder.url.appendingPathComponent("missing")).sessions(at: now).isEmpty)
        folder.close()
        precondition(!FileManager.default.fileExists(atPath: folder.url.path))

        // The news: silent at first, then every change into waiting, done or failed once, waiting first.
        var reminder = SessionReminder()
        func session(_ id: String, _ state: ClaudeSession.State, _ since: Double) -> ClaudeSession {
            ClaudeSession(id: id, folder: "/Users/me/code/\(id)", state: state, need: state == .waiting ? .permission : nil, since: Date(timeIntervalSince1970: since), seen: now)
        }
        precondition(reminder.news([session("a", .waiting, 1), session("b", .done, 1)], at: now).isEmpty)
        precondition(reminder.news([session("a", .waiting, 1), session("b", .done, 1)], at: now + 5).isEmpty)
        precondition(reminder.news([session("a", .working, 2), session("b", .working, 2)], at: now + 10).isEmpty)
        precondition(reminder.news([session("a", .done, 3), session("b", .waiting, 3)], at: now + 15).map(\.id) == ["b", "a"])
        precondition(reminder.news([session("a", .done, 3), session("b", .waiting, 3)], at: now + 20).isEmpty)
        // The same state again after some work is news again.
        precondition(reminder.news([session("a", .done, 3), session("b", .waiting, 4)], at: now + 25).map(\.id) == ["b"])
        precondition(reminder.news([session("a", .failed, 5), session("c", .idle, 5)], at: now + 30).map(\.id) == ["a"])
        // A new session that already waits is news. One that comes back after a sleep is not.
        precondition(reminder.news([session("d", .waiting, 6)], at: now + 35).map(\.id) == ["d"])
        precondition(reminder.news([], at: now + 600).isEmpty)
        precondition(reminder.news([session("d", .waiting, 6)], at: now + 900).isEmpty)
        precondition(reminder.news([session("a", .failed, 5)], at: now + 5000).isEmpty)
        precondition(reminder.news([session("a", .done, 7)], at: now + 5010).map(\.id) == ["a"])
        // The words, in both languages.
        AppLanguage.current = .en
        precondition(done.note == "Done · 2 min 14 s" && read(note("waiting", #","waiting_for":"permission prompt""#))?.note == "Needs your permission")
        precondition(ClaudeSession.length(9) == "9 s" && ClaudeSession.length(3725) == "1 h 2 min")
        AppLanguage.current = .uk
        precondition(done.note == "Готово · 2 хв 14 с" && read(note("waiting", #","waiting_for":"input needed""#))?.note == "Чекає на твою відповідь")
        print("PASS — session files of the plugin, apps to bring forward, the folder and its leftovers, news about sessions")
    }
}
