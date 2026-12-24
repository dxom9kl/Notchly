import Foundation
@main
struct DockUtilitiesTests {
    static func main() {
        let key = UUID(), other = UUID()
        let rows = QuickCommand.read("Focus (\(key))\nFocus (\(key))\nBuild & Run\t\(other)\nEmoji 🍎\n--help\n")
        precondition(rows.count == 3 && rows.first?.id == key.uuidString && rows[1].key == other)
        precondition(rows[1].runArguments == ["run",other.uuidString])
        precondition(rows[2].runArguments == ["run","Emoji 🍎"])
        precondition(QuickCommand(name:"-l",key:nil).runArguments == nil)
        precondition(QuickCommand(name:"a\nb",key:nil).runArguments == nil)
        precondition(QuickCommand.read(String(repeating:"repeat\n",count:100)).count == 1)
        let term = "Москва и Київ #1 C++? & x=2"
        for engine in DockSearch.urls.keys {
            let url = DockSearch.query(" \(term) ",engine:engine)!
            let q = URLComponents(url:url,resolvingAgainstBaseURL:false)!
            precondition(q.queryItems?.count == 1 && q.queryItems?.first?.value == term)
            precondition(q.queryItems?.first?.name == (engine == "YouTube" ? "search_query":"q"))
            precondition(url.fragment == nil && !url.absoluteString.contains("+"))
            precondition(DockSearch.query(" \n ",engine:engine) == nil)
        }
        for raw in ["javascript:alert(1)","mailto:x@example.com","file:///tmp/foo","https://me@host","/tmp","//host","http://","", "x\ny","data:text/plain,test","notchly-studio://screen","localhost:xyz"] {
            precondition(DockSearch.link(raw) == nil,raw)
        }
        precondition(DockSearch.link("example.com/foo")?.absoluteString == "https://example.com/foo")
        precondition(DockSearch.link("localhost:8080")?.port == 8080)
        precondition(DockSearch.link("https://example.com/?a=b#2")?.fragment == "2")
        let family:Character = "👨‍👩‍👧‍👦"
        precondition(EmojiList.choices("семья",recent:[],tone:4) == [family])
        precondition(EmojiList.choices("хомяк",recent:[],tone:0) == ["🐹"])
        for word in ["smile","усмішка","улыбка","love","снег","fire"] { precondition(!EmojiList.choices(word,recent:[],tone:0).isEmpty,word) }
        for tone in 0...5 {
            let hand = EmojiList.color("👍",tone:tone)
            precondition(String(hand).count == 1 && String(hand) == "👍"+EmojiList.tones[tone])
            precondition(EmojiList.color(family,tone:tone) == family)
            let choices = EmojiList.choices("",recent:[String(hand),String(family)],tone:tone)
            precondition(Set(choices).count == choices.count && Array(choices.prefix(2)) == [hand,family])
        }
        var recent:[String] = []
        for c in EmojiList.base { recent = EmojiList.adding(c,to:recent) }
        precondition(recent.count == 16 && Set(recent).count == 16)
        print("PASS — shortcut IDs, single search query, web-only links, emoji search, families, tones and recents")
    }
}
