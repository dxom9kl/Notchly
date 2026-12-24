import SwiftUI
import AppKit
import Contacts
import Combine

@MainActor
final class DockPeople: ObservableObject {
    struct Person: Identifiable, Sendable {
        let id:String
        let name:String
        let emails:[String]
        let phones:[String]
        var initials:String { name.split(separator:" ").prefix(2).compactMap(\.first).map(String.init).joined() }
        var addresses:[String] { phones + emails }
        /// Copied numbers often have invisible marks for the direction of the text around them.
        private static let hidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        static func phone(_ input:String) -> String? {
            let raw = input.trimmingCharacters(in:hidden)
            // What follows in words is an extension, and no part of the number.
            let digits = raw.prefix { $0.isNumber || $0.isWhitespace || "+()-‑–./".contains($0) }.compactMap { c -> String? in
                guard c.isNumber,let digit = c.wholeNumberValue,digit < 10 else { return nil }
                return String(digit)
            }.joined()
            guard (2...18).contains(digits.count) else { return nil }
            return (raw.first == "+" ? "+":"")+digits
        }
        static func unique(_ values:[String]) -> [String] {
            var seen = Set<String>()
            return values.map { $0.trimmingCharacters(in:hidden) }.filter {
                !$0.isEmpty && $0.count < 320 && !$0.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) &&
                    seen.insert($0).inserted
            }
        }
        func address(_ value:String,via scheme:String) -> URL? {
            guard ["tel","mailto","sms","facetime-audio"].contains(scheme) else { return nil }
            let path:String
            if phones.contains(value),let phone = Self.phone(value),scheme != "mailto" { path = phone }
            else if emails.contains(value),scheme != "tel",value.contains("@"),
                    value.rangeOfCharacter(from:CharacterSet(charactersIn:",;<>?#&\n\r")) == nil { path = value }
            else { return nil }
            var components = URLComponents()
            components.scheme = scheme;components.path = path
            return components.url
        }
    }

    typealias Records = @Sendable ([String],String) -> [Person]
    private let permission:()->Bool
    private let records:Records
    @Published private(set) var allowed:Bool
    @Published private(set) var selected: [String:Person] = [:]
    @Published private(set) var unread: Int?
    @Published private(set) var resolving = false
    @Published var mailError: String?
    private var mailJob: Task<Void,Never>?
    private var requested = Set<String>()
    private var loading: Task<Void,Never>?
    private var observing = Set<AnyCancellable>()
    private static var authorized: Bool { CNContactStore.authorizationStatus(for:.contacts) == .authorized }
    private let live:Bool
    private var sharing:NSSharingService?

    init(live:Bool = true,permission:(()->Bool)? = nil,records:Records? = nil) {
        self.live = live
        let check = permission ?? { live && DockPeople.authorized }
        self.permission = check
        self.allowed = check()
        self.records = records ?? { ids,text in live ? DockPeople.fetch(ids:ids,query:text):[] }
    }
    func grant() {
        guard live else { return }
        Task {
            _ = try? await CNContactStore().requestAccess(for:.contacts)
            refresh(force:true)
        }
    }
    nonisolated private static func fetch(ids:[String],query:String) -> [Person] {
        let fields: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for:.fullName),
                                         CNContactIdentifierKey as CNKeyDescriptor,
                                         CNContactEmailAddressesKey as CNKeyDescriptor,
                                         CNContactPhoneNumbersKey as CNKeyDescriptor]
        let db = CNContactStore()
        let predicate = ids.isEmpty ? CNContact.predicateForContacts(matchingName:query):CNContact.predicateForContacts(withIdentifiers:ids)
        let results = (try? db.unifiedContacts(matching:predicate,keysToFetch:fields)) ?? []
        return results.prefix(ids.isEmpty ? 36:ids.count).map { record in
            Person(id:record.identifier,name:CNContactFormatter.string(from:record,style:.fullName) ?? "—",
                   emails:Person.unique(record.emailAddresses.map { $0.value as String }),
                   phones:Person.unique(record.phoneNumbers.map { $0.value.stringValue }))
        }
    }
    func search(_ text:String) async -> [Person] {
        let q = String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(128))
        guard !q.isEmpty,permission() else { return [] }
        let value = await Task.detached(priority:.userInitiated) { [records] in records([],q) }.value
        return !Task.isCancelled && permission() ? value:[]
    }
    func contacts(_ entry:DockEntry) -> [Person] { allowed ? entry.members.compactMap { selected[$0] }:[] }

    func refresh(force:Bool = false) {
        let next = permission()
        guard next != allowed || force else { return }
        allowed = next
        loading?.cancel()
        selected = [:]
        resolving = false
        guard next,!requested.isEmpty else { return }
        resolving = true
        let ids = Array(requested)
        loading = Task { [weak self,records] in
            let people = await Task.detached(priority:.utility) { records(ids,"") }.value
            guard !Task.isCancelled,let self else { return }
            resolving = false
            guard permission() else { refresh();return }
            selected = Dictionary(people.filter { self.requested.contains($0.id) }.map { ($0.id,$0) },uniquingKeysWith:{ a,_ in a })
        }
    }
    func use(_ entries:[DockEntry]) {
        let widgets = entries.filter { $0.widget == .contact || $0.widget == .favorites }
        let ids = Set(widgets.flatMap(\.members))
        let changed = ids != requested
        requested = ids
        if widgets.isEmpty { observing.removeAll() }
        else if live && observing.isEmpty {
            NotificationCenter.default.publisher(for:.CNContactStoreDidChange)
                .debounce(for:.milliseconds(140),scheduler:DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh(force:true) }.store(in:&observing)
            NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification)
                .receive(on:DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in:&observing)
        }
        refresh(force:changed)
        let mail = live && entries.contains { $0.widget == .mail && $0.options["inbox"] == "1" }
        if !mail {
            if mailJob != nil { mailJob?.cancel(); mailJob = nil; unread = nil; mailError = nil }
        } else if mailJob == nil { readMail() }
    }
    /// macOS opens a compose window. Sending is always up to the user.
    func compose(_ person:Person,to address:String,files:[URL],mail:Bool) -> Bool {
        guard allowed,permission(),live,!files.isEmpty,files.allSatisfy({ $0.isFileURL }),
              person.address(address,via:mail ? "mailto":"sms") != nil,
              selected[person.id]?.addresses.contains(address) == true,
              let service = NSSharingService(named:mail ? .composeEmail:.composeMessage),
              service.canPerform(withItems:files) else { return false }
        sharing = service
        service.recipients = [address]
        service.perform(withItems:files)
        return true
    }
    nonisolated static func unreadValue(_ result:String) -> Int? {
        guard let count = Int(result.trimmingCharacters(in:.whitespacesAndNewlines)),count >= 0 else { return nil }
        return count
    }
    func readMail() {
        mailJob?.cancel()
        mailJob = Task { [weak self] in
            while !Task.isCancelled {
                let count = await Task.detached(priority:.utility) { () -> Int? in
                    if NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.mail").isEmpty { return nil }
                    // Only query a count from the unified inbox. Never read
                    // message fields or launch a background copy of Mail.
                    let source = """
                    with timeout of 3 seconds
                        if application id "com.apple.mail" is running then
                            tell application id "com.apple.mail" to return unread count of inbox
                        end if
                    end timeout
                    """
                    let process = Process(),output = Pipe()
                    process.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
                    process.arguments = ["-e",source]
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = output
                    process.standardError = FileHandle.nullDevice
                    do { try process.run() } catch { return nil }
                    // The fixed statement returns only a single integer.
                    process.waitUntilExit()
                    guard process.terminationStatus == 0,
                          let bytes = try? output.fileHandleForReading.read(upToCount:48),
                          let reply = String(data:bytes,encoding:.utf8) else { return nil }
                    return DockPeople.unreadValue(reply)
                }.value
                guard self != nil,!Task.isCancelled else { return }
                self?.unread = count
                self?.mailError = count == nil ? tr("Відкрий Mail і перевір дозвіл на автоматизацію.","Open Mail and check Automation access."):nil
                do { try await Task.sleep(for:.seconds(90),tolerance:.seconds(10)) } catch { return }
            }
        }
    }
}

struct DockPeopleFace:View {
    @ObservedObject var data:DockPeople
    let entry:DockEntry
    let unit:CGFloat
    var body:some View {
        let list = data.contacts(entry)
        if entry.widget == .mail {
            Image(systemName:"envelope.fill").font(.system(size:unit*0.61))
                .overlay(alignment:.topTrailing) {
                    if let n = data.unread {
                        Text(n > 99 ? "99+":"\(n)").font(.system(size:unit*0.2,weight:.bold)).foregroundStyle(.white)
                            .padding(3).background(n > 0 ? Color.red:Color.secondary,in:Capsule()).offset(x:5,y:-3)
                    } else { Text("—").font(.caption2).padding(3).background(.regularMaterial,in:Capsule()).offset(x:5,y:-3) }
                }
        } else if list.isEmpty {
            Image(systemName:entry.glyph).font(.system(size:unit*0.56))
        } else {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:unit*0.05) { faces(list) }.padding(.horizontal,unit*0.1)
                VStack(spacing:unit*0.05) { faces(list) }
            }
        }
    }
    private func faces(_ list:[DockPeople.Person]) -> some View {
        ForEach(Array(list.prefix(3))) { person in
            Text(person.initials).font(.system(size:unit*(list.count > 1 ? 0.19:0.32),weight:.bold,design:.rounded))
                .frame(width:unit*(list.count > 1 ? 0.53:0.84),height:unit*(list.count > 1 ? 0.53:0.84))
                .foregroundStyle(.white).background(LinearGradient(colors:[.teal,.indigo],startPoint:.top,endPoint:.bottom),in:Circle())
                .overlay(Circle().stroke(.white.opacity(0.45)))
        }
    }
}

struct DockPeoplePanel:View {
    @ObservedObject var data:DockPeople
    @ObservedObject var store:DockStore
    let profile:UUID
    let initial:DockEntry
    @State private var query = ""
    @State private var found = [DockPeople.Person]()
    @State private var composeFailed = false
    private var entry:DockEntry { store.options.profiles.first { $0.id == profile }?.items.first { $0.id == initial.id } ?? initial }
    var body:some View {
        if entry.widget == .mail {
            VStack(alignment:.leading,spacing:13) {
                if let count = data.unread {
                    Text("\(count)").font(.system(size:40,weight:.bold,design:.rounded))
                    Text(tr("Непрочитані у Вхідних","Unread in Inbox"))
                } else { Text("—").font(.largeTitle) }
                Toggle(tr("Читати кількість у Mail","Read the unread count in Mail"),isOn:Binding(get:{ entry.options["inbox"] == "1" },set:{ value in
                    store.edit(entry.id,profile:profile) { $0.options["inbox"] = value ? "1":nil }
                }))
                if let message = data.mailError { Text(message).font(.caption).foregroundStyle(.secondary) }
                DockAction(title:tr("Відкрити Mail","Open Mail"),symbol:"envelope") {
                    if let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.mail") { NSWorkspace.shared.open(path) }
                }
                DockAction(title:tr("Написати лист","New message"),symbol:"square.and.pencil") {
                    if let url = URL(string:"mailto:") { NSWorkspace.shared.open(url) }
                }
            }
        } else if !data.allowed {
            WidgetAccess(icon:"person.fill",name:tr("Контакти","Contacts"),URLKey:"Privacy_Contacts",request:data.grant)
        } else {
            VStack(alignment:.leading,spacing:10) {
                TextField(tr("Ім’я контакту","Search by name"),text:$query).textFieldStyle(.roundedBorder)
                ScrollView {
                    if data.resolving { ProgressView().controlSize(.small) }
                    if composeFailed {
                        Text(tr("Чернетка недоступна.","Couldn’t open a draft.","Не удалось открыть черновик."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    ForEach(data.contacts(entry)) { person in
                        HStack(spacing:13) {
                            Text(person.initials).font(.caption.bold()).frame(width:30,height:30)
                                .background(.indigo.gradient,in:Circle())
                            Text(person.name).lineLimit(1)
                            Spacer()
                            menu(person,scheme:"sms",symbol:"message",label:tr("Повідомлення","Messages","Сообщения"))
                            menu(person,scheme:"tel",symbol:"phone",label:tr("Виклик","Call","Позвонить"))
                            menu(person,scheme:"mailto",symbol:"envelope",label:tr("Лист","Email","Письмо"))
                            Menu {
                                ForEach(person.addresses,id:\.self) { address in
                                    if let url = person.address(address,via:"facetime-audio") {
                                        Link("FaceTime Audio · "+address,destination:url)
                                    }
                                }
                                Divider()
                                ForEach(person.addresses,id:\.self) { address in
                                    let mail = person.emails.contains(address)
                                    if person.address(address,via:mail ? "mailto":"sms") != nil {
                                        Button {
                                            let panel = NSOpenPanel()
                                            panel.allowsMultipleSelection = true
                                            guard panel.runModal() == .OK else { return }
                                            composeFailed = !data.compose(person,to:address,files:panel.urls,mail:mail)
                                        } label: {
                                            Label(tr("Файл у чернетку","Attach to draft","Файл в черновик")+" · "+address,systemImage:"paperclip")
                                        }
                                    }
                                }
                                Divider()
                                Button(tr("Прибрати","Remove","Убрать")) { remove(person.id) }
                            } label: { Image(systemName:"ellipsis") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .accessibilityLabel(tr("Дії","Actions","Действия"))
                        }.padding(.vertical,6)
                    }
                    if !data.resolving {
                        ForEach(entry.members.filter { data.selected[$0] == nil },id:\.self) { id in
                            HStack {
                                Text(tr("Контакт недоступний","Contact unavailable","Контакт недоступен"))
                                Spacer()
                                Button(tr("Прибрати","Remove","Убрать")) { remove(id) }
                            }.foregroundStyle(.secondary)
                        }
                    }
                    ForEach(found.filter { !entry.members.contains($0.id) }) { person in
                        DockAction(title:person.name,symbol:"plus.circle.fill") {
                            store.edit(entry.id,profile:profile) { item in
                                if entry.widget == .contact { item.members = [person.id] }
                                else if item.members.count < 24 { item.members.append(person.id) }
                            }
                            query = ""
                        }
                    }
                }
            }.onDisappear { query = "";found = [];composeFailed = false }.task(id:query) {
                if query.isEmpty { found = []; return }
                do { try await Task.sleep(for:.milliseconds(220)) } catch { return }
                let result = await data.search(query)
                if !Task.isCancelled && data.allowed { found = result }
            }
        }
    }
    private func remove(_ id:String) {
        store.edit(entry.id,profile:profile) { $0.members.removeAll { $0 == id } }
    }
    @ViewBuilder private func menu(_ person:DockPeople.Person,scheme:String,symbol:String,label:String) -> some View {
        let values = person.addresses.filter { person.address($0,via:scheme) != nil }
        if values.count == 1,let value = values.first,let url = person.address(value,via:scheme) {
            Link(destination:url) { Image(systemName:symbol) }.help(value).accessibilityLabel(label)
        } else if !values.isEmpty {
            Menu {
                ForEach(values,id:\.self) { value in
                    if let url = person.address(value,via:scheme) { Link(value,destination:url) }
                }
            } label: { Image(systemName:symbol) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(label).accessibilityLabel(label)
        }
    }
}
