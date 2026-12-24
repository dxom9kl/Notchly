import SwiftUI
import AppKit

@MainActor
final class WidgetDay: ObservableObject {
    struct Diary: Codable {
        var clocks: [UUID:WorkClock] = [:]
        var clockTabs: [UUID:[String:UUID]]?
        var water = WaterDay(date:Date())
        var quiet: WaterQuiet?
        var concealed: Set<UUID>?
        var notes: [UUID:String] = [:]
        var snippets: [String] = []
        var links: [URL] = []
        var labels:[String:String]?
        /// The tiles that had a note at the last look.
        var noted:Set<UUID>?
    }
    @Published private(set) var state: Diary
    private let defaults: UserDefaults
    private let key = "dock.diary.v1"
    private var tick: Task<Void,Never>?
    /// The display sleeps. Timers go on and ring, and the Dock says it when somebody is back.
    var suspended = false {
        didSet {
            guard !suspended else { return }
            if let text = late { late = nil;dock?.notify(text,seconds:Self.notice) }
            if running { advance() }
        }
    }
    private var late:String?
    private static let notice = 10.0
    /// Checks listen without a sound.
    var ring:()->Void = { NSSound(named:"Glass")?.play() }
    private var saveJob: Task<Void,Never>?
    weak var dock: DockStore?
    var running = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.state = defaults.data(forKey:key).flatMap { try? JSONDecoder().decode(Diary.self,from:$0) } ?? Diary()
        var seen = Set<URL>()
        state.links = state.links.filter { DockSearch.link($0.absoluteString) != nil && seen.insert($0).inserted }
    }
    func start(_ store:DockStore) {
        dock = store
        if !running { running = true; schedule() }
    }
    func stop() {
        running = false
        tick?.cancel()
        saveJob?.cancel()
        save()
    }
    func save() {
        if let bytes = try? JSONEncoder().encode(state) { defaults.set(bytes,forKey:key) }
    }
    func clock(_ entry:DockEntry) -> WorkClock {
        if let saved = state.clocks[entry.id] { return saved }
        switch entry.widget {
        case .stopwatch: return .init(kind:.stopwatch,duration:0)
        case .waterTimer: return .init(kind:.water,duration:3600)
        case .focus: return .init(kind:.focus,duration:1500)
        default: return .init(kind:.countdown,duration:300)
        }
    }
    func adjust(_ entry:DockEntry,_ apply:(inout WorkClock)->Void) {
        var result = clock(entry)
        apply(&result)
        state.clocks[entry.id] = result
        save(); schedule()
    }
    /// The three tabs are usable even if only a clock was added. Keep
    /// separate clocks for copies of a tile while preserving an in-flight
    /// countdown if the first tile is pinned, removed or restored.
    func companion(_ type:DockWidget, source:DockEntry, profile:DockProfile) -> DockEntry {
        if source.widget == type { return source }
        if let tile = profile.items.first(where:{ $0.widget == type }) { return tile }
        var item = DockEntry.widget(type)
        if let id = state.clockTabs?[profile.id]?[type.rawValue] { item.id = id }
        return item
    }
    func tidy(_ profiles:[DockProfile]) {
        var diary = state
        let pinned = Set(profiles.flatMap(\.items).map(\.id))
        var keys = pinned
        var map = [UUID:[String:UUID]]()
        for profile in profiles {
            var tabs = [String:UUID]()
            for type in [DockWidget.timer, .stopwatch] {
                let previous = diary.clockTabs?[profile.id]?[type.rawValue]
                let current = profile.items.first { $0.widget == type }?.id
                let id = current ?? previous ?? UUID()
                if let previous, previous != id, !pinned.contains(previous),
                   diary.clocks[id] == nil, let clock = diary.clocks[previous] {
                    diary.clocks[id] = clock
                }
                tabs[type.rawValue] = id
                keys.insert(id)
            }
            map[profile.id] = tabs
        }
        // A note outlives its tile: the next new one gets the text back.
        let noted = Set(profiles.flatMap(\.items).filter { $0.widget == .note }.map(\.id))
        for id in noted.subtracting(diary.noted ?? []) where diary.notes[id] == nil {
            guard let lost = diary.notes.keys.first(where:{ !pinned.contains($0) }) else { break }
            diary.notes[id] = diary.notes.removeValue(forKey:lost)
            // A text that nobody should read on the Dock stays hidden.
            if diary.concealed?.remove(lost) != nil { diary.concealed?.insert(id) }
        }
        let changed = diary.noted != noted
        diary.noted = noted
        guard changed || diary.clockTabs != map || !Set(diary.clocks.keys).isSubset(of:keys) else { return }
        diary.clockTabs = map
        diary.clocks = diary.clocks.filter { keys.contains($0.key) }
        state = diary
        save(); schedule()
    }
    private func schedule() {
        tick?.cancel()
        guard running else { return }
        let deadlines = state.clocks.values.compactMap { clock -> Date? in
            guard let date = clock.alarm else { return nil }
            return clock.kind == .water ? quiet.delivery(date) : date
        }
        guard let next = deadlines.min() else { return }
        tick = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(max(0.04,min(86400,next.timeIntervalSinceNow)))) } catch { return }
            self?.advance()
        }
    }
    var quiet:WaterQuiet { state.quiet ?? WaterQuiet() }
    func setQuiet(_ value:WaterQuiet) { state.quiet = value;save();schedule() }
    func advance(at date:Date = Date()) {
        var text: String?
        var changed = false
        for (id,var clock) in state.clocks {
            guard clock.finish(at:date) else { continue }
            changed = true
            state.clocks[id] = clock
            switch clock.kind {
            case .countdown: text = tr("Час вийшов","Time’s up")
            case .focus: text = clock.resting ? tr("Час на перерву","Time for a break"):tr("Перерва завершилась","Break finished")
            case .water:
                if text == nil,!quiet.muted(at:date) { text = tr("Час випити води","Time for water") }
            case .stopwatch: break
            }
        }
        if let text {
            if running { ring() }
            if suspended { late = text } else { dock?.notify(text,seconds:Self.notice) }
        }
        if changed { save() }
        schedule()
    }
    func water(_ delta:Int, at date:Date = Date()) {
        state.water.drink(delta,at:date)
        if delta > 0 {
            var clocks = state.clocks
            for (id,var clock) in state.clocks where clock.kind == .water && clock.active {
                clock.accumulated = 0;clock.started = date
                clocks[id] = clock
            }
            if state.clocks != clocks { state.clocks = clocks;schedule() }
        }
        save()
    }
    func hideNote(_ id:UUID) -> Binding<Bool> {
        Binding(get:{ self.state.concealed?.contains(id) == true },set:{ [weak self] new in
            guard let self else { return }
            var set = state.concealed ?? []
            if new { set.insert(id) } else { set.remove(id) }
            state.concealed = set
            save()
        })
    }
    func goal(_ n:Int) { state.water.goal = max(1,min(30,n)); save() }
    func note(_ id:UUID) -> Binding<String> {
        Binding(get:{ self.state.notes[id] ?? "" },set:{ [weak self] new in
            guard let self else { return }
            state.notes[id] = new.isEmpty ? nil:String(new.prefix(32000))
            saveJob?.cancel()
            saveJob = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(420)) } catch { return }
                self?.save()
            }
        })
    }
    func addSnippet(_ s:String) {
        let value = String(s.trimmingCharacters(in:.whitespacesAndNewlines).prefix(6000))
        guard !value.isEmpty else { return }
        state.snippets.removeAll { $0 == value }
        state.snippets.insert(value,at:0)
        state.snippets = Array(state.snippets.prefix(120))
        save()
    }
    func removeSnippet(_ s:String) { state.snippets.removeAll { $0 == s }; save() }
    func addLink(_ url:URL,label:String = "") {
        guard DockSearch.link(url.absoluteString) != nil,DockEntry.from(url)?.kind == .link else { return }
        if !state.links.contains(url) { state.links.insert(url,at:0) }
        if state.labels == nil { state.labels = [:] }
        let title = label.trimmingCharacters(in:.whitespacesAndNewlines)
        state.labels?[url.absoluteString] = title.isEmpty ? nil:String(title.prefix(120))
        save()
    }
    func title(_ url:URL) -> String { state.labels?[url.absoluteString] ?? url.host ?? url.absoluteString }
    func moveLink(_ url:URL,by step:Int) {
        guard let i = state.links.firstIndex(of:url),(-1...1).contains(step),
              state.links.indices.contains(i+step) else { return }
        state.links.swapAt(i,i+step)
        save()
    }
    func removeLink(_ url:URL) {
        state.links.removeAll { $0 == url }; state.labels?.removeValue(forKey:url.absoluteString); save()
    }
}

struct WidgetTimerFace: View {
    @ObservedObject var data: WidgetDay
    let entry: DockEntry
    let size: CGSize
    let theme: DockTheme
    private var u: CGFloat { min(size.width,size.height) }

    var body: some View {
        let timer = data.clock(entry)
        TimelineView(.periodic(from:Date(),by:timer.active ? 1:3600)) { instant in
            let date = instant.date
            let label = WorkClock.formatted(timer.seconds(date))
            if (entry.widget == .focus || entry.widget == .waterTimer) && size.width >= u*1.65 {
                HStack(spacing:u*0.07) {
                    VStack(alignment:.leading,spacing:0) {
                        if timer.kind == .focus {
                            Text((timer.resting ? tr("Перерва","Break","Отдых"):tr("Фокус","Focus","Фокус"))+" \((max(0, timer.rounds - (timer.resting ? 1:0))%4)+1)/4")
                                .font(.system(size:u*0.22,weight:.medium)).foregroundStyle(.secondary)
                        } else {
                            Label(tr("Вода","Water","Вода"),systemImage:"drop.fill")
                                .font(.system(size:u*0.21,weight:.semibold)).foregroundStyle(.cyan)
                        }
                        Text(label).font(.system(size:u*0.40,weight:.semibold,design:.rounded)).monospacedDigit()
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    Image(systemName:timer.active ? "pause.fill":"play.fill")
                        .font(.system(size:u*0.20,weight:.bold)).frame(width:u*0.58,height:u*0.58)
                        .background(.primary.opacity(0.11),in:Circle())
                }.lineLimit(1).minimumScaleFactor(0.62).padding(.horizontal,u*0.18)
            } else {
                let part = timer.progress(date)
                let value = timer.kind == .stopwatch ? part:1-part
                ZStack {
                    WidgetRing(value:value,color:entry.widget == .waterTimer ? .cyan:theme.tileInk,
                               track:theme.tileInk,line:max(1.3,u*0.06))
                    Text(label).font(.system(size:u*0.21,weight:.semibold,design:.rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.52).frame(width:u*0.71)
                }.frame(width:u*0.86,height:u*0.86)
            }
        }
    }
}

struct WidgetTimerPanel: View {
    @ObservedObject var data: WidgetDay
    let entry: DockEntry
    var timer: WorkClock { data.clock(entry) }
    private var presets: [Int] {
        switch timer.kind {
        case .water: [15,30,45,60,90]
        case .focus: [5,15,25,45,60]
        default: [1,5,10,25,60]
        }
    }
    var body: some View {
        VStack(spacing:12) {
            TimelineView(.periodic(from:Date(),by:timer.active ? (timer.kind == .stopwatch ? 0.1:1):3600)) { instant in
                let elapsed = timer.progress(instant.date)
                let part = timer.kind == .stopwatch ? elapsed:1-elapsed
                ZStack {
                    WidgetRing(value:part,color:timer.resting ? .mint:Color.primary.opacity(0.9),track:.primary,line:6)
                    VStack(spacing:2) {
                        Text(WorkClock.formatted(timer.seconds(instant.date))).font(.system(size:27,weight:.semibold,design:.rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.60)
                        if timer.kind == .stopwatch {
                            Text(String(format:".%01d",Int(timer.elapsed(instant.date)*10)%10)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else if timer.kind == .focus {
                            Text((timer.resting ? tr("Перерва","Break","Отдых"):tr("Фокус","Focus","Фокус"))+" · \(max(1,timer.rounds+(timer.resting ? 0:1)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(width:115)
                }.frame(width:136,height:136)
            }.contextMenu {
                if timer.kind != .stopwatch {
                    Button(tr("Додати хвилину","Add a minute","Добавить минуту")) { data.adjust(entry) { $0.duration = min(86400,$0.duration+60) } }
                        .disabled(timer.resting)
                }
            }
            if timer.kind == .stopwatch {
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(Array(timer.laps.enumerated()),id:\.offset) { index,time in
                            HStack {
                                Text("#\(timer.laps.count-index)").foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format:"+%.2f",time-(index+1 < timer.laps.count ? timer.laps[index+1]:0)))
                                Text(String(format:"%.2f s",time)).frame(minWidth:69,alignment:.trailing)
                            }.font(.caption.monospacedDigit())
                        }
                    }.padding(.horizontal,14)
                }.frame(minHeight:26,maxHeight:72)
            } else {
                HStack(spacing:4) {
                    ForEach(presets,id:\.self) { minutes in
                        let chosen = Int(timer.duration/60) == minutes && !timer.resting
                        Button {
                            data.adjust(entry) { $0.reset(); $0.duration = Double(minutes)*60 }
                        } label: {
                            Text(minutes == 60 ? tr("1 год","1 h","1 ч"):"\(minutes)"+tr(" хв"," min"," мин"))
                                .font(.system(size:11,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.72)
                                .frame(maxWidth:.infinity).frame(height:27)
                                .foregroundStyle(chosen ? Color.black:Color.primary)
                                .background(chosen ? Color.white:Color.primary.opacity(0.12),in:Capsule())
                        }.buttonStyle(.plain)
                    }
                }.disabled(timer.active)
            }
            if timer.kind == .water {
                VStack(spacing:9) {
                    HStack(spacing:8) {
                        Toggle(tr("Тиша","Quiet hours","Тихие часы"),isOn:quiet(\.enabled)).toggleStyle(.switch).controlSize(.small).fixedSize()
                        Spacer(minLength:0)
                        hour(quiet(\.from))
                        Text("–")
                        hour(quiet(\.until))
                    }.font(.callout)
                    Button { data.water(1) } label: {
                        Label(tr("Випив ще одну","I had a glass","Выпил стакан")+" · \(data.state.water.value(.now))/\(data.state.water.goal)",systemImage:"drop.fill")
                            .frame(maxWidth:.infinity,minHeight:27)
                    }.buttonStyle(.borderedProminent).tint(.blue)
                }
            }
            HStack(spacing:7) {
                action(timer.active ? tr("Пауза","Pause","Пауза"):tr("Пуск","Start","Старт")) {
                    data.adjust(entry) { $0.toggle(Date()) }
                }
                if timer.kind == .stopwatch {
                    action(tr("Коло","Lap","Круг")) { data.adjust(entry) { $0.mark(Date()) } }.disabled(!timer.active)
                }
                action(tr("Скинути","Reset","Сбросить")) { data.adjust(entry) { $0.reset() } }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func quiet<Value>(_ path:WritableKeyPath<WaterQuiet,Value>) -> Binding<Value> {
        Binding(get:{ data.quiet[keyPath:path] },set:{ next in
            var value = data.quiet
            value[keyPath:path] = next
            data.setQuiet(value)
        })
    }
    private func hour(_ hour:Binding<Int>) -> some View {
        Picker("",selection:hour) {
            ForEach(0..<24,id:\.self) { n in Text(String(format:"%02d:00",n)).tag(n) }
        }.labelsHidden().controlSize(.small).fixedSize().disabled(!data.quiet.enabled)
    }
    private func action(_ title:String,_ work:@escaping ()->Void) -> some View {
        Button(action:work) {
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
                .font(.system(size:12,weight:.semibold)).frame(maxWidth:96).frame(height:33)
                .background(.primary.opacity(0.11),in:Capsule())
        }.buttonStyle(.plain)
    }
}

struct WidgetDailyFace: View {
    @ObservedObject var day: WidgetDay
    let entry: DockEntry
    let unit: CGFloat
    var horizontal = false

    var body: some View {
        if entry.widget == .note {
            let concealed = day.state.concealed?.contains(entry.id) == true
            let note = concealed ? "••••••" : day.state.notes[entry.id] ?? ""
            HStack(spacing:unit*0.15) {
                Image(systemName:"note.text").font(.system(size:unit*0.52,weight:.medium)).foregroundStyle(Color(dock:0xffd66a))
                if horizontal {
                    Text(note.isEmpty ? tr("Занотувати…","Write a note…","Новая заметка…"):note)
                        .font(.system(size:unit*0.235,weight:.medium)).multilineTextAlignment(.leading).lineLimit(2)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }.padding(.horizontal,unit*0.17)
        } else {
            TimelineView(.everyMinute) { tick in
                let n = day.state.water.value(tick.date), goal = day.state.water.goal
                let value = min(1,Double(n)/Double(max(1,goal)))
                if !horizontal || entry.widget == .waterMini {
                    glass(value,n,goal)
                } else {
                    HStack(spacing:unit*0.1) {
                        if entry.widget == .glass {
                            glass(value,n,goal)
                        } else {
                            ZStack {
                                WidgetRing(value:value,color:.cyan,track:.cyan,line:unit*0.075)
                                Image(systemName:"drop.fill").font(.system(size:unit*0.27)).foregroundStyle(.cyan)
                            }.frame(width:unit*0.65,height:unit*0.65)
                        }
                        Text("\(n)/\(goal)").font(.system(size:unit*0.31,weight:.semibold,design:.rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth:.infinity)
                        Image(systemName:"plus").font(.system(size:unit*0.22,weight:.bold)).frame(width:unit*0.53,height:unit*0.53)
                            .background(.cyan.opacity(0.22),in:Circle())
                    }.padding(.horizontal,unit*0.14)
                }
            }
        }
    }
    private func glass(_ value:Double,_ n:Int,_ goal:Int) -> some View {
        ZStack(alignment:.bottom) {
            RoundedRectangle(cornerRadius:unit*0.17).fill(.cyan.opacity(0.12))
            Rectangle().fill(LinearGradient(colors:[.cyan,.blue],startPoint:.top,endPoint:.bottom))
                .frame(height:value*unit*0.78)
            VStack(spacing:1) {
                Image(systemName:"drop.fill").font(.system(size:unit*0.27))
                if entry.widget != .glass {
                    Text(entry.widget == .waterMini ? "\(n)":"\(n)/\(goal)").font(.system(size:unit*0.20,weight:.bold,design:.rounded))
                }
            }.frame(maxHeight:.infinity)
        }.frame(width:unit*0.63,height:unit*0.78).clipShape(RoundedRectangle(cornerRadius:unit*0.17))
            .overlay(RoundedRectangle(cornerRadius:unit*0.17).strokeBorder(.cyan.opacity(0.67)))
    }
}

struct WidgetDailyPanel: View {
    @ObservedObject var day: WidgetDay
    let entry: DockEntry
    var body: some View {
        if entry.widget == .note {
            VStack(alignment:.leading,spacing:9) {
                TextEditor(text:day.note(entry.id)).font(.system(size:15)).scrollContentBackground(.hidden)
                    .padding(9).background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
                Toggle(tr("Приховати текст у Dock","Hide text on the Dock","Скрыть текст в Dock"),isOn:day.hideNote(entry.id))
                    .toggleStyle(.switch).controlSize(.small)
            }
        } else {
            VStack(spacing:18) {
                WidgetDailyFace(day:day,entry:entry,unit:110)
                HStack(spacing:25) {
                    Button { day.water(-1) } label: { Image(systemName:"minus").frame(width:14,height:16) }
                    Text("\(day.state.water.value(.now)) / \(day.state.water.goal)").font(.title.bold()).monospacedDigit()
                    Button { day.water(1) } label: { Image(systemName:"plus").frame(width:14,height:16) }
                }.buttonStyle(.bordered)
                Stepper(tr("Мета на день","Daily goal")+" · \(day.state.water.goal)",
                        value:Binding(get:{ day.state.water.goal },set:day.goal),in:1...30)
            }.padding(.horizontal,18).frame(maxWidth:.infinity)
        }
    }
}
