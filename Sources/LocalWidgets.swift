import Foundation
import Combine

struct LocalWidgetRef:Codable,Identifiable,Equatable {
    var recipe:WidgetRecipe
    var path:String?
    var approval:String?
    var seconds:Int?
    var name:String?
    var width:Double?
    var id:String { recipe.id }
    var title:String { name ?? recipe.name }
    var units:Double { width ?? recipe.span }
    var period:Int { max(10,min(seconds ?? Int(recipe.period),86400)) }
    var receives:Bool { !recipe.web && recipe.command == nil }
}

struct WidgetReading {
    var packet:WidgetPacket?
    var changed:Date?
    var issue:RecipeIssue?
    var files:WidgetFiles?
    var digest:String?
    var busy = false
}

@MainActor
final class LocalWidgets:ObservableObject {
    static let key = "dock.widget.folders.v1"
    @Published private(set) var list:[LocalWidgetRef]
    @Published private(set) var readings = [String:WidgetReading]()
    @Published private(set) var accepting:Bool
    @Published var issue:RecipeIssue?
    private var active = Set<String>()
    private var saving = false
    private let defaults:UserDefaults
    private let inbox:WidgetInbox
    private var updates:AnyCancellable?
    private var cycles = [String:Task<Void,Never>]()
    private var jobs = [String:Task<Void,Never>]()
    private var next = Set<String>()
    private var epochs = [String:UUID]()

    init(_ defaults:UserDefaults, inbox:WidgetInbox = .current,listen:Bool = true) {
        self.defaults = defaults
        self.inbox = inbox
        var seen = Set<String>()
        let data = defaults.data(forKey:Self.key) ?? Data()
        list = ((try? JSONDecoder().decode([LocalWidgetRef].self,from:data)) ?? []).filter {
            WidgetRecipe.validID($0.id) && seen.insert($0.id).inserted
        }
        accepting = defaults.bool(forKey:WidgetInbox.enabledKey)
        if listen {
            updates = DistributedNotificationCenter.default().publisher(for:WidgetInbox.update,object:Bundle.main.bundleIdentifier as NSString?)
                .receive(on:DispatchQueue.main).sink { [weak self] _ in
                    guard let self,accepting else { return }
                    for ref in list where ref.receives { readInbox(ref.id) }
                }
        }
    }

    deinit {
        for task in cycles.values { task.cancel() }
        for task in jobs.values { task.cancel() }
    }
    func find(_ id:String) -> LocalWidgetRef? { list.first { $0.id == id } }
    private func save() {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data,forKey:Self.key) }
    }
    private func change(_ id:String,_ fn:(inout LocalWidgetRef)->Void) {
        guard let i = list.firstIndex(where:{ $0.id == id }) else { return }
        var value = list[i]
        fn(&value)
        if list[i] != value { list[i] = value;save() }
    }
    func setAccepting(_ value:Bool) {
        accepting = value
        defaults.set(value,forKey:WidgetInbox.enabledKey)
        defaults.synchronize()
        if value { for ref in list where ref.receives { readInbox(ref.id) } }
    }
    func customize(_ id:String,name:String?,seconds:Int?,width:Double?) {
        let clean = name?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        change(id) {
            $0.name = clean.isEmpty ? nil:String(clean.prefix(64))
            $0.seconds = seconds.map { min(86400,max(10,$0)) }
            $0.width = width.map { min(4,max(1,$0)) }
        }
        schedule(id)
    }
    func registerInbox(_ id:String) throws {
        guard WidgetRecipe.validID(id) else { throw RecipeIssue.invalid }
        guard find(id) == nil else { throw RecipeIssue.duplicate }
        list.append(.init(recipe:.init(id:id,name:id,view:"push")))
        save()
        readInbox(id)
    }
    static func inspect(_ url:URL) async throws -> WidgetFiles {
        let work = Task.detached(priority:.utility) { try WidgetFiles.read(url) }
        do { return try await withTaskCancellationHandler { try await work.value } onCancel:{ work.cancel() } }
        catch is CancellationError { throw CancellationError() }
        catch let problem as RecipeIssue { throw problem }
        catch { throw RecipeIssue.folder }
    }
    func register(_ folder:URL) async throws -> String {
        let files = try await Self.inspect(folder)
        let recipe = files.recipe
        guard find(recipe.id) == nil else { throw RecipeIssue.duplicate }
        list.append(.init(recipe:recipe,path:folder.standardizedFileURL.path))
        save()
        readings[recipe.id] = WidgetReading(issue:recipe.needsConsent ? .notAllowed:nil,digest:files.digest)
        if !recipe.needsConsent { readInbox(recipe.id) }
        return recipe.id
    }

    func unregister(_ id:String) {
        cancel(id)
        active.remove(id)
        readings.removeValue(forKey:id)
        list.removeAll { $0.id == id }
        save()
    }
    func approve(_ id:String,digest:String) {
        guard readings[id]?.digest == digest,let item = find(id),item.recipe.needsConsent else { return }
        change(id) { $0.approval = digest }
        refresh(id)
    }
    func revoke(_ id:String) {
        cancel(id)
        change(id) { $0.approval = nil }
        readings[id] = .init(issue:.notAllowed,digest:readings[id]?.digest)
    }
    func webError(_ id:String,digest:String) {
        guard readings[id]?.files?.digest == digest else { return }
        cancel(id)
        readings[id] = .init(issue:.web,digest:digest)
    }

    func use(_ ids:Set<String>,saving:Bool) {
        let now = ids.intersection(Set(list.map(\.id)))
        let removed = active.subtracting(now),added = now.subtracting(active)
        let paceChanged = self.saving != saving
        active = now
        self.saving = saving
        for id in removed {
            cancel(id)
            if readings[id]?.files != nil { readings[id]?.files = nil }
        }
        for id in added { refresh(id) }
        if paceChanged { for id in now.subtracting(added) { schedule(id) } }
    }

    private func readInbox(_ id:String) {
        let value = inbox.last(id)
        if let old = readings[id],!old.busy,old.issue == nil,old.files == nil,old.digest == nil,
           old.changed == value?.1,old.packet == value?.0 { return }
        readings[id] = WidgetReading(packet:value?.0,changed:value?.1)
    }
    private func cancel(_ id:String) {
        cycles.removeValue(forKey:id)?.cancel()
        epochs[id] = nil
        next.remove(id)
        jobs[id]?.cancel()
        if readings[id]?.busy == true { readings[id]?.busy = false }
    }
    private func schedule(_ id:String) {
        cycles.removeValue(forKey:id)?.cancel()
        guard let item = find(id),active.contains(id),item.path != nil,
              (!item.recipe.needsConsent || item.approval != nil),readings[id]?.issue != .web else { return }
        let delay = Double(saving ? max(60,item.period):item.period)
        cycles[id] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for:.seconds(delay),tolerance:.seconds(min(8,delay*0.05))) }
            catch { return }
            self?.refresh(id)
        }
    }

    /// A manual reload while a command is running queues a single refresh.
    /// Hiding a Dock cancels the task and excludes stale output.
    func refresh(_ id:String) {
        guard let item = find(id) else { return }
        if jobs[id] != nil { next.insert(id);return }
        guard let path = item.path else { readInbox(id); return }
        cycles.removeValue(forKey:id)?.cancel()
        let epoch = UUID()
        epochs[id] = epoch
        readings[id,default:.init()].busy = true
        jobs[id] = Task { @MainActor [weak self] in
            defer { self?.complete(id,epoch) }
            do {
                let files = try await Self.inspect(URL(fileURLWithPath:path,isDirectory:true))
                try Task.checkCancellation()
                guard files.recipe.id == item.id else { throw RecipeIssue.invalid }
                let ok = item.approval == files.digest
                self?.change(id) { $0.recipe = files.recipe;if !ok { $0.approval = nil } }
                if files.recipe.needsConsent && !ok {
                    self?.readings[id] = .init(issue:item.approval == nil ? .notAllowed:.changed,digest:files.digest)
                    return
                }
                if !files.recipe.needsConsent { self?.readInbox(id); return }
                var data:WidgetPacket?
                if files.recipe.command != nil {
                    data = try await WidgetJob.execute(files,approved:item.approval)
                }
                try Task.checkCancellation()
                guard self?.epochs[id] == epoch else { return }
                let live = self?.active.contains(id) == true
                self?.readings[id] = .init(packet:data,changed:Date(),files:live && files.recipe.web ? files:nil,digest:files.digest)
            } catch {
                guard !Task.isCancelled,self?.epochs[id] == epoch else { return }
                let issue = (error as? RecipeIssue) ?? .folder
                // A folder that is away for a moment, like one on another disk, changes nothing about its contents.
                if [.invalid,.large,.description,.version,.changed].contains(issue) {
                    self?.change(id) { $0.approval = nil }
                }
                self?.readings[id] = .init(issue:issue)
            }
        }
    }
    private func complete(_ id:String,_ epoch:UUID) {
        jobs.removeValue(forKey:id)
        if epochs[id] == epoch {
            epochs[id] = nil
            if readings[id]?.busy == true { readings[id]?.busy = false }
            schedule(id)
        }
        if next.remove(id) != nil { refresh(id) }
    }
}
