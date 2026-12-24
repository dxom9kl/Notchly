import SwiftUI
import AppKit
import Contacts

@MainActor
final class DockPeople: ObservableObject {
    struct Person: Identifiable,Sendable {
        var id: String
        var name: String
        var email: String?
        var phone: String?
        var initials:String { name.split(separator:" ").prefix(2).compactMap(\.first).map(String.init).joined() }
        var mailURL: URL? {
            guard let email else { return nil }
            var c = URLComponents(); c.scheme = "mailto"; c.path = email
            return c.url
        }
        func phoneURL(_ scheme:String) -> URL? {
            guard let digits = phone?.filter({ $0.isNumber || $0 == "+" }),!digits.isEmpty else { return nil }
            return URL(string:scheme+":"+digits)
        }
    }
    @Published private(set) var allowed = authorized
    @Published private(set) var selected: [String:Person] = [:]
    @Published private(set) var unread: Int?
    @Published var mailError: String?
    private var mailJob: Task<Void,Never>?
    private var requested = Set<String>()
    private var loading: Task<Void,Never>?
    private static var authorized: Bool { CNContactStore.authorizationStatus(for:.contacts) == .authorized }
    func grant() {
        Task {
            _ = try? await CNContactStore().requestAccess(for:.contacts)
            allowed = Self.authorized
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
        return results.prefix(36).map { record in
            Person(id:record.identifier,name:CNContactFormatter.string(from:record,style:.fullName) ?? "—",
                   email:record.emailAddresses.first?.value as String?,phone:record.phoneNumbers.first?.value.stringValue)
        }
    }
    func search(_ text:String) async -> [Person] {
        let q = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty, Self.authorized else { return [] }
        return await Task.detached(priority:.userInitiated) { Self.fetch(ids:[],query:q) }.value
    }
    func contacts(_ entry:DockEntry) -> [Person] { entry.members.compactMap { selected[$0] } }
    func use(_ entries:[DockEntry]) {
        allowed = Self.authorized
        let identifiers = Set(entries.filter { $0.widget == .contact || $0.widget == .favorites }.flatMap(\.members))
        if identifiers != requested || !allowed {
            loading?.cancel(); selected = [:]
            requested = allowed ? identifiers:[]
            if !requested.isEmpty {
                loading = Task { [weak self] in
                    let ids = Array(identifiers)
                    let results = await Task.detached(priority:.utility) { Self.fetch(ids:ids,query:"") }.value
                    guard !Task.isCancelled else { return }
                    self?.selected = Dictionary(results.map { ($0.id,$0) },uniquingKeysWith:{ a,_ in a })
                }
            }
        }
        let mail = entries.contains { $0.widget == .mail && $0.options["inbox"] == "1" }
        if !mail { mailJob?.cancel(); mailJob = nil; unread = nil; mailError = nil }
        else if mailJob == nil { readMail() }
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
                    var error: NSDictionary?
                    let result = NSAppleScript(source:source)?.executeAndReturnError(&error)
                    guard error == nil,let result else { return nil }
                    return Int(result.int32Value)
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
                            .padding(3).background(.red,in:Capsule()).offset(x:5,y:-3)
                    }
                }
        } else if list.isEmpty {
            Image(systemName:entry.glyph).font(.system(size:unit*0.56))
        } else {
            HStack(spacing:-unit*0.24) {
                ForEach(Array(list.prefix(3))) { person in
                    Text(person.initials).font(.system(size:unit*(list.count > 1 ? 0.19:0.32),weight:.bold,design:.rounded))
                        .frame(width:unit*(list.count > 1 ? 0.53:0.84),height:unit*(list.count > 1 ? 0.53:0.84))
                        .foregroundStyle(.white).background(LinearGradient(colors:[.teal,.indigo],startPoint:.top,endPoint:.bottom),in:Circle())
                        .overlay(Circle().stroke(.white.opacity(0.45)))
                }
            }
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
    private var entry:DockEntry { store.options.profiles.first { $0.id == profile }?.items.first { $0.id == initial.id } ?? initial }
    var body:some View {
        if entry.widget == .mail {
            VStack(alignment:.leading,spacing:13) {
                if let count = data.unread {
                    Text("\(count)").font(.system(size:40,weight:.bold,design:.rounded))
                    Text(tr("Непрочитані у Вхідних","Unread in Inbox"))
                }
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
                    ForEach(data.contacts(entry)) { person in
                        HStack(spacing:12) {
                            Text(person.name).lineLimit(1)
                            Spacer()
                            if let email = person.mailURL { Link(destination:email) { Image(systemName:"envelope") }.help(person.email ?? "") }
                            if let tel = person.phoneURL("tel") { Link(destination:tel) { Image(systemName:"phone") }.help(person.phone ?? "") }
                            if let sms = person.phoneURL("sms") { Link(destination:sms) { Image(systemName:"message") } }
                            Button { store.edit(entry.id,profile:profile) { $0.members.removeAll { $0 == person.id } } }
                                label:{ Image(systemName:"minus.circle") }.buttonStyle(.plain)
                        }.padding(.vertical,7)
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
            }.task(id:query) {
                if query.isEmpty { found = []; return }
                do { try await Task.sleep(for:.milliseconds(220)) } catch { return }
                let result = await data.search(query)
                if !Task.isCancelled { found = result }
            }
        }
    }
}
