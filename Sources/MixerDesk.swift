import SwiftUI
import AppKit

@MainActor
final class MixerDesk:ObservableObject {
    @Published private(set) var visible:[String:MixerPlan] = [:]
    @Published private(set) var levels:[String:Int] = [:]
    @Published private(set) var working = Set<String>()
    @Published private(set) var failure:MixerError?
    private let engine:MixerEngine
    private var epoch = 0
    private var latest = -1
    private var panelOpen = false
    private var updates:Task<Void,Never>?
    private var sliders = [String:Task<Void,Never>]()

    init(engine:MixerEngine = .init()) { self.engine = engine }

    func display(_ open:Bool) {
        panelOpen = open
        monitor()
    }
    func finish() {
        guard updates != nil || !levels.isEmpty || !working.isEmpty || !sliders.isEmpty || !visible.isEmpty else { return }
        epoch &+= 1
        updates?.cancel();updates = nil
        sliders.values.forEach { $0.cancel() }
        sliders = [:];working = [];levels = [:];visible = [:];failure = nil
        Task { [engine] in await engine.reset() }
    }

    func reset() {
        finish()
        if panelOpen { monitor() }
    }

    func adjust(_ name:String,level:Int,plan:MixerPlan? = nil) {
        let desired = min(100,max(0,level))
        let version = epoch
        let creating = levels[name] == nil
        guard !working.contains(name),(!creating || plan != nil || desired == 100) else { return }
        if creating { working.insert(name) }
        else { levels[name] = desired }
        if !creating,desired < 100,sliders[name] != nil { return }
        if desired == 100 { working.insert(name) }
        sliders[name]?.cancel()
        sliders[name] = Task { [weak self,engine] in
            while !Task.isCancelled {
                // Sample the latest value at most once per frame. Repeated
                // slider events must not postpone updates until mouse-up.
                if !creating && desired < 100 {
                    do { try await Task.sleep(for:.milliseconds(14)) } catch { return }
                }
                guard !Task.isCancelled,let self,version == epoch else { return }
                let amount = creating ? desired:(levels[name] ?? 100)
                let result = await engine.adjust(name,percent:amount,approved:plan)
                guard !Task.isCancelled,version == epoch else { return }
                if !creating,amount < 100,levels[name] != amount { continue }
                working.remove(name)
                sliders[name] = nil
                accept(result)
                monitor()
                return
            }
        }
    }

    private func accept(_ snapshot:MixerSnapshot) {
        guard latest < snapshot.serial else { return }
        latest = snapshot.serial
        var current = snapshot.levels
        for name in sliders.keys where levels[name] != nil { current[name] = levels[name] }
        if levels != current { levels = current }
        if visible != snapshot.choices { visible = snapshot.choices }
        if failure != snapshot.error { failure = snapshot.error }
    }
    private func monitor() {
        guard updates == nil,panelOpen || !levels.isEmpty || !working.isEmpty else { return }
        let version = epoch
        updates = Task { [weak self,engine] in
            while !Task.isCancelled {
                let info = await engine.scan()
                guard !Task.isCancelled,let self,version == epoch else { return }
                accept(info)
                if !panelOpen && levels.isEmpty && working.isEmpty { updates = nil;return }
                let delay:Double = !levels.isEmpty ? 0.9:1.75
                do { try await Task.sleep(for:.seconds(delay),tolerance:.milliseconds(90)) } catch { return }
            }
        }
    }
    deinit { updates?.cancel(); sliders.values.forEach { $0.cancel() } }
}

struct MixerPanel:View {
    @ObservedObject var desk:MixerDesk
    @State private var selection:String?
    @State private var amount = 75.0

    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            if let error = desk.failure {
                Label(message(error),systemImage:"exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            if desk.visible.isEmpty && desk.failure == nil {
                ContentUnavailableView(tr("Немає активного звуку","Nothing playing","Сейчас тихо"),systemImage:"speaker.slash",
                    description:Text(tr("Почни відтворення в програмі.","Start playback in an app.","Начни воспроизведение в приложении.")))
            } else {
                ScrollView {
                    LazyVStack(spacing:8) {
                        ForEach(desk.visible.keys.sorted(),id:\.self) { id in
                            if let plan = desk.visible[id] { control(id,plan) }
                        }
                    }
                }.scrollIndicators(.never)
            }
            HStack {
                Text(tr("Лише для поточного виходу","Current output only","Только для текущего выхода")).foregroundStyle(.secondary)
                Spacer(minLength:6)
                Button(tr("Повернути всі","Restore all","Сбросить всё")) { selection = nil;desk.reset() }
                    .controlSize(.small).disabled(desk.levels.isEmpty && desk.working.isEmpty)
            }.font(.caption)
        }
        .onAppear { desk.display(true) }
        .onDisappear { desk.display(false) }
    }
    private func control(_ name:String,_ plan:MixerPlan) -> some View {
        // The sound of a browser comes from a helper without a name.
        let instance = NSRunningApplication.runningApplications(withBundleIdentifier:AudioOutputs.normalize(name)).first
            ?? plan.processes.first.flatMap { NSRunningApplication(processIdentifier:$0.pid) }
        let level = desk.levels[name]
        let title = instance?.localizedName ?? name
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                if let icon = instance?.icon {
                    Image(nsImage:icon).resizable().frame(width:27,height:27)
                } else {
                    Image(systemName:"speaker.wave.2").frame(width:27,height:27)
                }
                Text(verbatim:title).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:6)
                if desk.working.contains(name) { ProgressView().controlSize(.small) }
                else if let level {
                    Text(String(level)+"%").monospacedDigit().foregroundStyle(.mint)
                    Button { desk.adjust(name,level:100) } label: { Image(systemName:"arrow.counterclockwise") }
                        .buttonStyle(.plain).help(tr("Відновити звук","Restore sound","Вернуть исходную громкость"))
                } else {
                    Button(selection == name ? tr("Скасувати","Cancel","Отмена"):tr("Налаштувати","Adjust","Настроить")) {
                        amount = 75
                        selection = selection == name ? nil:name
                    }.controlSize(.small)
                }
            }
            if level != nil {
                HStack(spacing:8) {
                    Button { desk.adjust(name,level:0) } label:{ Image(systemName:"speaker.slash.fill") }
                        .help(tr("Вимкнути звук","Mute","Без звука")).buttonStyle(.plain)
                    Slider(value:Binding(get:{ Double(desk.levels[name] ?? 100) },
                                          set:{ desk.adjust(name,level:min(99,Int($0.rounded()))) }),in:0...99)
                        .controlSize(.small).tint(.mint).accessibilityLabel(title)
                }
            } else if selection == name && !desk.working.contains(name) {
                Text(tr("Для цієї програми потрібен доступ до системного звуку. Звук одразу йде на поточний вихід без збереження.",
                        "Requires system audio access for this app. Sound goes straight to this output without being saved.",
                        "Для этого приложения нужен доступ к системному звуку. Звук идёт сразу на текущий выход без сохранения."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Slider(value:$amount,in:0...99).controlSize(.small).accessibilityLabel(title)
                    Button(tr("Увімкнути","Enable","Включить")+" · "+String(Int(amount.rounded()))+"%") {
                        selection = nil
                        desk.adjust(name,level:Int(amount.rounded()),plan:plan)
                    }.controlSize(.small)
                }
            }
        }.padding(10).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:13))
    }
    private func message(_ error:MixerError) -> String {
        switch error {
        case .unsupported,.unavailable:
            tr("Потрібен стереовихід без входів на macOS 14.2+. AirPlay не підтримується.",
               "Requires a stereo output with no inputs on macOS 14.2+. AirPlay is unavailable.",
               "Нужен стереовыход без входов на macOS 14.2 или новее. AirPlay не поддерживается.")
        case .changed:
            tr("Вихід чи програма змінились. Відновлено початкову гучність.",
               "Output or app changed. Original volume restored.","Выход или приложение изменились. Исходная громкость восстановлена.")
        case .access,.failed:
            tr("Не вдалося змінити гучність. Перевір доступ до системного звуку.",
               "Couldn’t adjust volume. Check system audio access.","Не удалось изменить громкость. Проверь доступ к системному звуку.")
        }
    }
}
