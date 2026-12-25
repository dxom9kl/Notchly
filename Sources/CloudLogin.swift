import AppKit
import CryptoKit
import Network

/// Desktop OAuth authorization code flow. Bind only to IPv4 loopback, on
/// a fresh random port. A sign-in always starts from a visible user action.
struct CloudProof {
    let state:String
    let verifier:String
    init() {
        var rng = SystemRandomNumberGenerator()
        func token() -> String {
            Self.encoded(Data((0..<48).map { _ in UInt8.random(in:0...255,using:&rng) }))
        }
        state = token();verifier = token()
    }
    static func encoded(_ data:Data) -> String {
        data.base64EncodedString().replacingOccurrences(of:"=",with:"").replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_")
    }
    static func callback(_ port:UInt16) -> String { "http://127.0.0.1:\(port)/" }
    func address(client:String,port:UInt16) throws -> URL {
        guard CloudDrive.validClient(client),port>0 else { throw CloudError.setup }
        let challenge = Self.encoded(Data(SHA256.hash(data:Data(verifier.utf8))))
        let fields = [("client_id",client),("redirect_uri",Self.callback(port)),("response_type","code"),
                      ("scope",CloudDrive.scope),("code_challenge",challenge),("code_challenge_method","S256"),
                      ("state",state),("access_type","offline"),("prompt","consent select_account")]
        guard let url = URL(string:"https://accounts.google.com/o/oauth2/v2/auth?"+CloudPath.query(fields)) else { throw CloudError.setup }
        return url
    }
    func response(_ header:String,port:UInt16) throws -> CloudDrive.Authorization? {
        guard header.utf8.count<=16384 else { return nil }
        let lines = header.components(separatedBy:"\r\n")
        let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
        guard hosts.count == 1,hosts[0].dropFirst(5).trimmingCharacters(in:.whitespaces) == "127.0.0.1:\(port)",
              let fields = lines.first?.split(separator:" "),fields.count==3,fields[0]=="GET",
              fields[1].hasPrefix("/?"),let parts = URLComponents(string:String(fields[1])),parts.fragment == nil,
              let args = parts.queryItems else { return nil }
        func parameter(_ name:String) -> String? {
            let found = args.filter { $0.name == name }
            return found.count == 1 ? found[0].value:nil
        }
        guard parameter("state") == state else { return nil }
        if parameter("error") != nil { throw CloudError.account }
        guard let code = parameter("code"),CloudPath.token(code) else { throw CloudError.reply }
        return .init(code:code,verifier:verifier,redirect:Self.callback(port))
    }
}

@MainActor
final class CloudLogin {
    private var ticket:CheckedContinuation<CloudDrive.Authorization,Error>?
    private var socket:NWListener?
    private var pending = [UUID:NWConnection]()
    private var timer:Task<Void,Never>?
    private let proof = CloudProof()
    private var port:UInt16 = 0

    func authorize(client:String) async throws -> CloudDrive.Authorization {
        guard CloudDrive.validClient(client),ticket == nil else { throw CloudError.setup }
        let settings = NWParameters.tcp
        settings.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        let listener = try NWListener(using:settings)
        socket = listener
        listener.newConnectionLimit = 24
        listener.stateUpdateHandler = { [weak self] status in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch status {
                case .ready:
                    guard let port = self.socket?.port?.rawValue,self.port == 0,
                          let login = try? self.proof.address(client:client,port:port) else {
                        self.end(.failure(CloudError.setup));return
                    }
                    self.port = port
                    if !NSWorkspace.shared.open(login) { self.end(.failure(CloudError.offline)) }
                case .failed,.waiting:self.end(.failure(CloudError.offline))
                default:break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.receive(connection) }
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { done in
                ticket = done;listener.start(queue:.main)
                timer = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for:.seconds(200)) } catch { return }
                    self?.end(.failure(CloudError.timeout))
                }
            }
        } onCancel:{
            Task { @MainActor [weak self] in self?.end(.failure(CancellationError())) }
        }
    }

    private func receive(_ connection:NWConnection) {
        guard ticket != nil,pending.count<5,case let .hostPort(host,_) = connection.endpoint,
              host == .ipv4(.loopback) else { connection.cancel();return }
        let id = UUID()
        pending[id] = connection
        connection.start(queue:.main)
        read(id,Data())
        Task { @MainActor [weak self] in
            try? await Task.sleep(for:.seconds(6))
            self?.pending.removeValue(forKey:id)?.cancel()
        }
    }
    private func read(_ id:UUID,_ previous:Data) {
        guard let connection = pending[id] else { return }
        connection.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self] data,_,finished,error in
            MainActor.assumeIsolated {
                guard let self,self.pending[id] != nil else { return }
                var request = previous
                if let data { request.append(data) }
                if !finished,error == nil,request.count<16384,request.range(of:Data("\r\n\r\n".utf8)) == nil {
                    self.read(id,request);return
                }
                self.respond(id,request)
            }
        }
    }
    private func respond(_ id:UUID,_ request:Data) {
        guard let connection = pending.removeValue(forKey:id) else { return }
        let result:Result<CloudDrive.Authorization,Error>?
        do { result = try proof.response(String(decoding:request,as:UTF8.self),port:port).map(Result.success) }
        catch { result = .failure(error) }
        let status = result == nil ? "400 Bad Request":"200 OK"
        let page = "<!doctype html><meta charset=\"utf-8\"><title>Notchly</title><h2>Notchly Studio</h2>"
            + (result == nil ? "Invalid request.":tr("Повернися до Notchly Studio.","Return to Notchly Studio.","Вернись в Notchly Studio."))
        let head = "HTTP/1.1 "+status+"\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
            + "Content-Security-Policy: default-src 'none'\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n"
            + "Content-Length: \(page.utf8.count)\r\n\r\n"
        connection.send(content:Data((head+page).utf8),completion:.contentProcessed { _ in connection.cancel() })
        if let result { end(result) }
    }
    private func end(_ result:Result<CloudDrive.Authorization,Error>) {
        guard let ticket else { return }
        self.ticket = nil
        socket?.cancel();socket = nil
        timer?.cancel();timer = nil
        for item in pending.values { item.cancel() }
        pending.removeAll()
        ticket.resume(with:result)
    }
}
