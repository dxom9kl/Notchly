import Foundation

typealias CloudProgress = @Sendable (Double)->Void
enum CloudBody:Sendable {
    case none,bytes(Data),file(URL)
}

struct CloudResponse:Sendable {
    let status:Int
    var data = Data()
    var location:String?
    func ok() throws {
        switch status {
        case 200..<300:return
        case 401:throw CloudError.credentials
        case 403:throw CloudError.denied
        default:throw CloudError.server(status)
        }
    }
    func parse<T:Decodable>(_ type:T.Type) throws -> T {
        try ok()
        guard let value = try? JSONDecoder().decode(type,from:data) else { throw CloudError.reply }
        return value
    }
}

struct CloudHTTP:Sendable {
    typealias Loader = @Sendable (URLRequest,CloudBody,@escaping CloudProgress) async throws -> CloudResponse
    let loader:Loader
    static let shared = Self { request,body,progress in
        try await CloudConnection(progress).run(request,body:body)
    }
    func send(_ request:URLRequest,body:CloudBody = .none,progress:@escaping CloudProgress = { _ in }) async throws -> CloudResponse {
        guard let url = request.url,CloudPath.https(url) else { throw CloudError.setup }
        try Task.checkCancellation()
        do {
            let reply = try await loader(request,body,progress)
            try Task.checkCancellation()
            return reply
        } catch let problem as CloudError { throw problem }
        catch is CancellationError { throw CancellationError() }
        catch let err as URLError where err.code == .cancelled { throw CancellationError() }
        catch let err as URLError where err.code == .timedOut { throw CloudError.timeout }
        catch { throw CloudError.offline }
    }
}

/// Called on the upload session's serial delegate queue. Throttle before
/// enqueuing UI work. Send the last sample immediately even on fast uploads.
struct CloudProgressPace {
    private var last: Int64 = -1
    private var next = 0.0

    mutating func sample(_ perMille:Int64, at now:TimeInterval) -> Double? {
        guard perMille > last, perMille == 1000 || now >= next else { return nil }
        next = now + 1.0/12
        last = perMille
        return Double(perMille)/1000
    }
}

/// Dedicated upload session. No cookies, shared credentials, URL cache or
/// redirects. A custom host cannot redirect a file or tokens to another site.
private final class CloudConnection:NSObject,URLSessionDataDelegate,@unchecked Sendable {
    private let lock = NSLock()
    private var current:URLSessionTask?
    private var blocked = false
    private var reply:CheckedContinuation<CloudResponse,Error>?
    private var bytes = Data()
    private var pace = CloudProgressPace()
    private var bad = false
    private let progress:CloudProgress
    init(_ progress:@escaping CloudProgress) { self.progress = progress }
    func run(_ request:URLRequest,body:CloudBody) async throws -> CloudResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil;configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3600
        let session = URLSession(configuration:configuration,delegate:self,delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.reply = continuation
                let task:URLSessionTask
                switch body {
                case .none:task = session.dataTask(with:request)
                case .bytes(let data):task = session.uploadTask(with:request,from:data)
                case .file(let url):task = session.uploadTask(with:request,fromFile:url)
                }
                lock.withLock {
                    current = task
                    if blocked { task.cancel() } else { task.resume() }
                }
            }
        } onCancel:{
            self.lock.withLock { self.blocked = true;self.current?.cancel() }
        }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didSendBodyData bytesSent:Int64,
                    totalBytesSent:Int64,totalBytesExpectedToSend:Int64) {
        guard totalBytesExpectedToSend>0 else { return }
        let perMille = Int64(min(1000,max(0,1000*Double(totalBytesSent)/Double(totalBytesExpectedToSend))))
        if let sample = pace.sample(perMille, at:ProcessInfo.processInfo.systemUptime) { progress(sample) }
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
        guard bytes.count+data.count <= 2_000_000 else {
            bad = true;dataTask.cancel();return
        }
        bytes.append(data)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        lock.withLock { current = nil }
        guard let reply else { return }
        self.reply = nil
        if bad { reply.resume(throwing:CloudError.reply) }
        else if let error { reply.resume(throwing:error) }
        else if let response = task.response as? HTTPURLResponse {
            reply.resume(returning:CloudResponse(status:response.statusCode,data:bytes,
                                                 location:response.value(forHTTPHeaderField:"Location")))
        } else { reply.resume(throwing:CloudError.reply) }
    }
}
