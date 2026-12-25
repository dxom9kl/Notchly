import AppKit
import Combine

enum CloudPhase:Equatable {
    case idle,preparing,review,sending,failed(String),sent(URL)
}

struct CloudDraft {
    let file:CloudPayload
    let preview:CGImage
    let dimensions:CGSize
    let settings:CloudOptions
    let staging:URL
    func clear() {
        guard staging.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL,
              staging.lastPathComponent.hasPrefix("Notchly-send-"),
              UUID(uuidString:String(staging.lastPathComponent.dropFirst(13))) != nil,
              file.file.deletingLastPathComponent().standardizedFileURL == staging.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at:staging)
    }
    static func folder() throws -> URL {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Notchly-send-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return temp
    }
}

@MainActor
final class CloudDesk:ObservableObject {
    private let defaults:UserDefaults
    private let http:CloudHTTP
    @Published private(set) var options:CloudOptions
    @Published private(set) var unlocked:Bool
    @Published private(set) var signedIn = false
    @Published private(set) var entries:[CloudLog]
    @Published private(set) var phase = CloudPhase.idle
    @Published private(set) var progress:Double = 0
    @Published private(set) var connecting = false
    @Published var message:String?
    @Published var auth = CloudAuth()
    private(set) var draft:CloudDraft?
    private var generation:UUID?
    private var work:Task<Void,Never>?
    private var connect:Task<Void,Never>?
    private var closeTask:Task<Void,Never>?
    var writeLink:(String)->Void = { _ in }
    var optionsChanged:()->Void = {}
    var changed:(CloudPhase)->Void = { _ in }
    var settings:()->Void = {}
    var active:Bool { options.active }
    var pending:Bool { connecting || work != nil }
    var canSendMovies:Bool { active && options.host != .imgbb }
    var serial:UUID? { generation }
    init(_ storage:UserDefaults,http:CloudHTTP = .shared) {
        defaults = storage
        self.http = http
        let chosen = CloudOptions.read(storage.data(forKey:CloudOptions.key))
        options = chosen;unlocked = !chosen.remember
        entries = chosen.log ? CloudLog.load(storage.data(forKey:CloudLog.key)):[]
    }
    func change(_ edit:(inout CloudOptions)->Void) {
        var next = options
        edit(&next)
        guard next != options else { return }
        if next.remember != options.remember {
            do {
                if next.remember && !unlocked { throw CloudError.storage }
                try CloudVault.store(next.remember ? auth:nil)
                unlocked = true
            } catch { message = CloudError.storage.localizedDescription;return }
        }
        if !next.log && options.log { clearLog() }
        if CloudS3.binding(next) != CloudS3.binding(options) {
            auth.clearS3();next.publicRead = false
        }
        if next.host != options.host || !next.active {
            cancelLogin()
            message = nil
        }
        if draft != nil || work != nil { cancel() }
        options = next
        defaults.set(try? JSONEncoder().encode(next),forKey:CloudOptions.key)
        optionsChanged()
    }
    func unlock() {
        guard options.remember && !unlocked else { return }
        do {
            auth = try CloudVault.unlock()
            if auth.service != CloudS3.binding(options) { auth.clearS3() }
            unlocked = true;signedIn = !auth.refresh.isEmpty;message = nil
        } catch { message = CloudError.storage.localizedDescription }
    }
    func useCredentials() {
        guard unlocked else { return }
        if options.host == .s3 { auth.service = CloudS3.binding(options) }
        do {
            if options.remember { try CloudVault.store(auth) }
            message = options.remember ? tr("Збережено у В’язці ключів","Saved to Keychain","Сохранено в Связке ключей"):
                tr("До виходу з Notchly","Until you quit Notchly","До выхода из Notchly")
        } catch { message = CloudError.storage.localizedDescription }
    }
    func signOut() {
        cancelLogin();cancel()
        auth.signOut();signedIn = false;message = nil
        if options.remember,unlocked {
            do { try CloudVault.store(auth) }
            catch { message = CloudError.storage.localizedDescription }
        }
    }
    func signIn() {
        guard !connecting,unlocked,active,options.host == .drive else { return }
        connecting = true;message = nil
        let config = auth
        connect = Task { @MainActor [weak self,http] in
            let login = CloudLogin()
            do {
                let proof = try await login.authorize(client:config.clientID)
                try Task.checkCancellation()
                let response = try await CloudDrive.login(config,http:http,authorization:proof)
                try Task.checkCancellation()
                guard let self,config.clientID == auth.clientID,let refresh = response.refresh_token,CloudPath.token(refresh) else {
                    throw CloudError.account
                }
                auth.signOut();auth.refresh = refresh;signedIn = true
                useCredentials()
                NSApp.activate(ignoringOtherApps:true)
            } catch where !Task.isCancelled {
                self?.message = (error as? CloudError ?? .account).localizedDescription
            } catch {}
            if !Task.isCancelled { self?.connect = nil;self?.connecting = false }
        }
    }
    func cancelLogin() {
        connect?.cancel();connect = nil;connecting = false
    }
    func clearLog() {
        entries = []
        defaults.removeObject(forKey:CloudLog.key)
    }

    func stage(_ prepare:@escaping @Sendable (CloudOptions,URL) async throws -> CloudDraft) {
        guard active else { return }
        if phase != .idle {
            if case .sent = phase { cancel() }
            else { changed(phase);return }
        }
        let id = UUID()
        generation = id;progress = 0
        publish(.preparing)
        work = Task { @MainActor [weak self,options] in
            var folder:URL?
            defer { if let folder { try? FileManager.default.removeItem(at:folder) } }
            do {
                let temp = try CloudDraft.folder();folder = temp
                let result = try await prepare(options,temp)
                try Task.checkCancellation()
                guard let self,generation == id,options == self.options else { return }
                guard result.staging == temp,result.settings == options else { throw CloudError.changed }
                folder = nil;draft = result
                work = nil;publish(.review)
            } catch where !Task.isCancelled {
                self?.failed(error,id)
            } catch {}
        }
    }
    func approve() {
        guard phase == .review,work == nil,let id = generation,let draft else { return }
        guard options == draft.settings else { failed(CloudError.changed,id);return }
        // Upload is a clear wish, so the saved credentials may be read now.
        if !unlocked { unlock() }
        guard unlocked else { failed(CloudError.credentials,id);return }
        let transfer = CloudTransfer(file:draft.file,options:options,auth:auth)
        do { try transfer.validate() }
        catch { failed(error,id);return }
        progress = 0
        publish(.sending)
        work = Task { @MainActor [weak self,http] in
            do {
                let result = try await transfer.run(http:http) { [weak self] value in
                    Task { @MainActor [weak self] in
                        guard let self,self.generation == id,self.phase == .sending else { return }
                        self.progress = max(self.progress,value)
                    }
                }
                try Task.checkCancellation()
                guard let self,generation == id,options == draft.settings else { return }
                if options.host == .drive {
                    guard auth.clientID == transfer.auth.clientID,auth.refresh == transfer.auth.refresh else { throw CloudError.changed }
                    auth.directoryID = result.auth.directoryID;auth.directoryName = result.auth.directoryName
                    auth.refresh = result.auth.refresh
                    if options.remember { try? CloudVault.store(auth) }
                }
                if options.log {
                    let row = CloudLog(id:id,date:.now,host:options.host,name:draft.file.name,size:draft.file.size,link:result.url)
                    entries = Array(([row]+entries).prefix(50))
                    defaults.set(try? JSONEncoder().encode(entries),forKey:CloudLog.key)
                }
                work = nil;progress = 1
                draft.clear()
                writeLink(result.url.absoluteString)
                publish(.sent(result.url))
                closeTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for:.seconds(5)) } catch { return }
                    if self?.generation == id { self?.cancel() }
                }
            } catch where !Task.isCancelled { self?.failed(error,id) }
            catch {}
        }
    }
    func retry() {
        guard case .failed = phase,let draft,options == draft.settings else { cancel();return }
        publish(.review)
    }
    private func failed(_ error:Error,_ id:UUID) {
        guard generation == id else { return }
        work = nil
        publish(.failed((error as? CloudError ?? .file).localizedDescription))
    }
    private func publish(_ value:CloudPhase) { phase = value;changed(value) }
    func cancel() {
        generation = nil
        closeTask?.cancel();closeTask = nil
        work?.cancel();work = nil
        draft?.clear();draft = nil
        if phase != .idle { publish(.idle) }
    }
    func shutdown() {
        cancelLogin();cancel()
        auth = .init();signedIn = false
    }
}
