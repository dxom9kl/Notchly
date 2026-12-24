import SwiftUI
import AppKit

@MainActor
final class WidgetDay: ObservableObject {
    struct Diary: Codable {
        var clocks: [UUID:WorkClock] = [:]
        var water = WaterDay(date:Date())
        var notes: [UUID:String] = [:]
        var snippets: [String] = []
        var links: [URL] = []
    }
    @Published private(set) var state: Diary
    private let defaults: UserDefaults
    private let key = "dock.diary.v1"
    private var tick: Task<Void,Never>?
    private var saveJob: Task<Void,Never>?
    weak var dock: DockStore?
    var running = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.state = defaults.data(forKey:key).flatMap { try? JSONDecoder().decode(Diary.self,from:$0) } ?? Diary()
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
    func tidy(_ profiles:[DockProfile]) {
        let keys = Set(profiles.flatMap(\.items).map(\.id))
        if !Set(state.clocks.keys).isSubset(of:keys) {
            state.clocks = state.clocks.filter { keys.contains($0.key) }
            save(); schedule()
        }
    }
    private func schedule() {
        tick?.cancel()
        guard running,let next = state.clocks.values.compactMap(\.alarm).min() else { return }
        tick = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(max(0.04,min(86400,next.timeIntervalSinceNow)))) } catch { return }
            self?.advance()
        }
    }
    func advance() {
        let date = Date()
        var text: String?
        for (id,var clock) in state.clocks {
            guard clock.finish(at:date) else { continue }
            state.clocks[id] = clock
            switch clock.kind {
            case .countdown: text = tr("Час вийшов","Time’s up")
            case .focus: text = clock.resting ? tr("Час на перерву","Time for a break"):tr("Перерва завершилась","Break finished")
            case .water: text = tr("Час випити води","Time for water")
            case .stopwatch: break
            }
        }
        if let text { dock?.notify(text); save() }
        schedule()
    }
    func water(_ delta:Int) {
        state.water.drink(delta,at:Date())
        save()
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
    func addLink(_ url:URL) {
        guard DockEntry.from(url)?.kind == .link else { return }
        state.links.removeAll { $0 == url }; state.links.insert(url,at:0)
        save()
    }
    func removeLink(_ url:URL) { state.links.removeAll { $0 == url }; save() }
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
            if entry.widget == .focus || entry.widget == .waterTimer || size.width < u*1.39 {
                ZStack {
                    WidgetRing(value:timer.progress(date),color:entry.widget == .waterTimer ? .cyan:theme.accent,track:theme.foreground)
                    VStack(spacing:1) {
                        Image(systemName:timer.resting ? "cup.and.saucer.fill":entry.glyph).font(.system(size:u*0.23))
                        Text(label).font(.system(size:u*0.19,weight:.bold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    }.frame(width:u*0.75)
                }.frame(width:u*0.94,height:u*0.94)
            } else {
                HStack(spacing:5) {
                    Image(systemName:timer.active ? "pause.fill":entry.glyph).font(.system(size:u*0.34))
                    Text(label).font(.system(size:u*0.40,weight:.semibold,design:.rounded)).monospacedDigit().minimumScaleFactor(0.52).lineLimit(1)
                }
            }
        }
    }
}

struct WidgetTimerPanel: View {
    @ObservedObject var data: WidgetDay
    let entry: DockEntry
    var timer: WorkClock { data.clock(entry) }
    var body: some View {
        VStack(spacing:12) {
            TimelineView(.periodic(from:Date(),by:timer.active ? 1:3600)) { instant in
                ZStack {
                    WidgetRing(value:timer.progress(instant.date),color:timer.resting ? .mint:.cyan,line:6)
                    VStack(spacing:2) {
                        Text(WorkClock.formatted(timer.seconds(instant.date))).font(.system(size:31,weight:.semibold,design:.rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.66)
                        if timer.kind == .focus {
                            Text((timer.resting ? tr("Перерва","Break"):tr("Фокус","Focus"))+" · \(timer.rounds+1)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(width:122)
                }.frame(width:149,height:149)
            }
            HStack(spacing:20) {
                Button { data.adjust(entry) { $0.reset() } } label: { Image(systemName:"arrow.counterclockwise") }
                    .help(tr("Скинути","Reset"))
                Button { data.adjust(entry) { $0.toggle(Date()) } } label: {
                    Image(systemName:timer.active ? "pause.fill":"play.fill").frame(width:43,height:43)
                        .background(.white,in:Circle()).foregroundStyle(.black)
                }.help(timer.active ? tr("Пауза","Pause"):tr("Пуск","Start"))
                if timer.kind == .stopwatch {
                    Button { data.adjust(entry) { $0.mark(Date()) } } label: { Image(systemName:"flag.fill") }
                        .disabled(!timer.active)
                } else {
                    Button { data.adjust(entry) { $0.duration += 60 } } label: { Image(systemName:"plus.circle") }
                        .help(tr("Додати хвилину","Add a minute")).disabled(timer.resting)
                }
            }.font(.system(size:17)).buttonStyle(.plain)
            if timer.kind == .stopwatch {
                ScrollView {
                    ForEach(Array(timer.laps.enumerated()),id:\.offset) { index,time in
                        HStack { Text("#\(timer.laps.count-index)"); Spacer(); Text(String(format:"%.2f s",time)).monospacedDigit() }
                    }
                }
            } else {
                HStack {
                    ForEach([1,5,15,25,45,60],id:\.self) { minutes in
                        Button("\(minutes)") {
                            data.adjust(entry) { $0.reset(); $0.duration = Double(minutes)*60 }
                        }.buttonStyle(.bordered).controlSize(.small)
                    }
                }.disabled(timer.active)
                Text(tr("Хвилини","Minutes")).foregroundStyle(.secondary).font(.caption)
            }
        }.frame(maxWidth:.infinity)
    }
}

struct WidgetDailyFace: View {
    @ObservedObject var day: WidgetDay
    let entry: DockEntry
    let unit: CGFloat
    var body: some View {
        if entry.widget == .note {
            ZStack(alignment:.topLeading) {
                RoundedRectangle(cornerRadius:unit*0.20).fill(LinearGradient(colors:[.yellow,Color(dock:0xffdb85)],startPoint:.top,endPoint:.bottom))
                VStack(alignment:.leading,spacing:2) {
                    Capsule().fill(.black.opacity(0.27)).frame(width:unit*0.43,height:2)
                    Text(day.state.notes[entry.id] ?? entry.label).font(.system(size:unit*0.19,weight:.medium)).lineLimit(3)
                        .multilineTextAlignment(.leading).foregroundStyle(.black.opacity(0.85))
                }.padding(unit*0.12)
            }.frame(width:unit*0.86,height:unit*0.90)
        } else {
            let n = day.state.water.value(.now), goal = day.state.water.goal
            let value = min(1,Double(n)/Double(max(1,goal)))
            ZStack(alignment:.bottom) {
                RoundedRectangle(cornerRadius:unit*0.18).fill(.cyan.opacity(0.13))
                Rectangle().fill(LinearGradient(colors:[.cyan,.blue],startPoint:.top,endPoint:.bottom))
                    .frame(height:value*unit*0.87)
                VStack(spacing:1) {
                    Image(systemName:entry.widget == .glass ? "waterbottle.fill":"drop.fill").font(.system(size:unit*0.3))
                    if entry.widget != .glass {
                        Text(entry.widget == .waterMini ? "\(n)":"\(n)/\(goal)").font(.system(size:unit*0.22,weight:.bold,design:.rounded))
                    }
                }.frame(maxHeight:.infinity)
            }.frame(width:unit*0.75,height:unit*0.87).clipShape(RoundedRectangle(cornerRadius:unit*0.18))
                .overlay(RoundedRectangle(cornerRadius:unit*0.18).strokeBorder(.cyan.opacity(0.67)))
        }
    }
}

struct WidgetDailyPanel: View {
    @ObservedObject var day: WidgetDay
    let entry: DockEntry
    var body: some View {
        if entry.widget == .note {
            TextEditor(text:day.note(entry.id)).font(.system(size:15)).scrollContentBackground(.hidden)
                .padding(9).background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
        } else {
            VStack(spacing:18) {
                WidgetDailyFace(day:day,entry:entry,unit:110)
                HStack(spacing:25) {
                    Button { day.water(-1) } label: { Image(systemName:"minus") }
                    Text("\(day.state.water.value(.now)) / \(day.state.water.goal)").font(.title.bold()).monospacedDigit()
                    Button { day.water(1) } label: { Image(systemName:"plus") }
                }.buttonStyle(.bordered)
                Stepper(tr("Мета на день","Daily goal")+" · \(day.state.water.goal)",
                        value:Binding(get:{ day.state.water.goal },set:day.goal),in:1...30)
            }.padding(.horizontal,18).frame(maxWidth:.infinity)
        }
    }
}
