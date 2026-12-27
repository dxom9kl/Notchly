import Foundation

/// A serial, in-memory fake. No account, clipboard, Keychain or network
/// is consulted. Values below are deliberately synthetic.
private actor UploadStub {
    struct Call {
        let url:URL
        let action:String
        let data:Data?
        let upload:Bool
    }
    var calls = [Call]()
    var responses:[CloudResponse]
    init(_ replies:[CloudResponse]) { responses = replies }
    nonisolated var http:CloudHTTP {
        .init { request,body,progress in
            progress(0.2);progress(0.8)
            return try await self.send(request,body:body)
        }
    }
    private func send(_ request:URLRequest,body:CloudBody) throws -> CloudResponse {
        let data:Data?,file:Bool
        switch body {
        case .none:data = nil;file = false
        case .file:data = nil;file = true
        case .bytes(let value):data = value;file = false
        }
        calls.append(.init(url:request.url!,action:request.httpMethod!,data:data,upload:file))
        guard !responses.isEmpty else { throw URLError(.timedOut) }
        return responses.removeFirst()
    }
    var list:[Call] { calls }
}

@main
enum CloudTests {
    static func response(_ json:String) -> CloudResponse { .init(status:200,data:Data(json.utf8)) }
    static func check(_ issue:CloudError,_ run:() async throws -> Void) async {
        do { try await run();preconditionFailure("Missing \(issue)") }
        catch { precondition(error as? CloudError == issue) }
    }
    static func drive(_ file:CloudPayload) async throws {
        var options = CloudOptions()
        options.active = true
        var auth = CloudAuth()
        auth.clientID = "example.apps.googleusercontent.com"
        auth.refresh = "test-refresh"
        let token = response(#"{"access_token":"test-access"}"#)
        let session = CloudResponse(status:200,location:"https://www.googleapis.com/upload/drive/v3/files?upload_id=fixture")
        let foreign = response(#"{"files":[{"id":"unrelated","name":"Notchly"}]}"#)
        let own = response(#"{"files":[{"id":"owned","name":"Notchly","appProperties":{"notchlyStudio":"1"}}]}"#)
        let result = response(#"{"id":"video-1","webViewLink":"https://other.invalid/file/d/bad"}"#)
        for create in [false,true] {
            let stub = UploadStub(create ? [token,foreign,response(#"{"id":"owned"}"#),session,result]:[token,own,session,result])
            let out = try await CloudTransfer(file:file,options:options,auth:auth).run(http:stub.http)
            let list = await stub.list
            precondition(list.count == (create ? 5:4))
            precondition(list[0].url.host == "oauth2.googleapis.com" && list[0].action == "POST")
            precondition(list[1].url.query?.contains("appProperties") == true)
            let meta = try JSONSerialization.jsonObject(with:list[list.count-2].data!) as! [String:Any]
            precondition(meta["parents"] as? [String] == ["owned"])
            precondition(list.last!.action == "PUT" && list.last!.upload)
            precondition(list.allSatisfy { $0.url.host?.hasSuffix("googleapis.com") == true && !$0.url.path.contains("permissions") })
            precondition(out.url.absoluteString == "https://drive.google.com/file/d/video-1/view")
            precondition(out.auth.directoryID == "owned")
            var saved = out.auth
            saved.signOut()
            precondition(saved.refresh.isEmpty && saved.directoryID.isEmpty && saved.directoryName.isEmpty)
        }
        let wrong = UploadStub([token,own,.init(status:200,location:"https://other.invalid/download")])
        await check(.reply) { _ = try await CloudTransfer(file:file,options:options,auth:auth).run(http:wrong.http) }
        let requests = await wrong.list
        precondition(requests.count == 3 && !requests.contains(where:\.upload))
        let proof = CloudProof()
        let login = try proof.address(client:auth.clientID,port:12458)
        let callback = "GET /?state=\(proof.state)&code=demo HTTP/1.1\r\nHost: 127.0.0.1:12458\r\n\r\n"
        let approved = try proof.response(callback,port:12458)
        precondition(approved?.code == "demo" && approved?.verifier.count == 64)
        let mismatch = try proof.response(callback.replacingOccurrences(of:proof.state,with:"another"),port:12458)
        let otherPort = try proof.response(callback,port:18000)
        precondition(mismatch == nil && otherPort == nil)
        precondition(login.host == "accounts.google.com" && !login.absoluteString.contains(proof.verifier))
    }

    static func s3(_ file:CloudPayload) async throws {
        var options = CloudOptions()
        options.active = true;options.host = .s3
        options.bucket = "demo-uploads";options.endpoint = "https://storage.example.invalid"
        options.prefix = "{yyyy}/{MM}/{dd}"
        options.base = "https://files.example.invalid/base"
        var auth = CloudAuth()
        auth.secret = "synthetic-only";auth.access = "fake";auth.service = CloudS3.binding(options)
        let target = try CloudS3(options,file:file)
        let request = try target.request(file,auth:auth,now:file.created)
        precondition(request.url?.absoluteString == "https://storage.example.invalid/demo-uploads/2026/07/04/hello%20world.png")
        precondition(request.value(forHTTPHeaderField:"x-amz-acl") == nil)
        // Independently verified fixed fixture (Python stdlib hmac).
        precondition(request.value(forHTTPHeaderField:"Authorization")?.hasSuffix("c341ac992f2f16ee83abdf3cc04eaba00c7c85366bbfe81b1572ebb8442a0b60") == true)
        let good = UploadStub([.init(status:200)])
        let out = try await CloudTransfer(file:file,options:options,auth:auth).run(http:good.http)
        precondition(out.url.absoluteString == "https://files.example.invalid/base/2026/07/04/hello%20world.png")
        options.publicRead = true
        let publicRequest = try CloudS3(options,file:file).request(file,auth:auth,now:file.created)
        precondition(publicRequest.value(forHTTPHeaderField:"x-amz-acl") == "public-read")
        let rejected = UploadStub([.init(status:403)])
        await check(.denied) { _ = try await CloudTransfer(file:file,options:options,auth:auth).run(http:rejected.http) }
        let calls = await rejected.list
        precondition(calls.count == 1)
        options.virtualHost = true
        let virtual = try CloudS3(options,file:file)
        precondition(virtual.upload.host == "demo-uploads.storage.example.invalid")
        await check(.credentials) { _ = try virtual.request(file,auth:auth,now:file.created) }
        options.prefix = "a/../b"
        await check(.setup) { _ = try CloudS3(options,file:file) }
        options.prefix = "Файли 2"
        let unicode = try CloudS3(options,file:file)
        precondition(unicode.upload.absoluteString.contains("%D0%A4") && unicode.upload.absoluteString.contains("%20"))
        options.endpoint = "http://insecure.example.invalid"
        await check(.setup) { _ = try CloudS3(options,file:file) }
    }
    static func main() async throws {
        var pace = CloudProgressPace()
        let samples = (0...1000).compactMap { pace.sample(Int64($0),at:Double($0)/1000) }
        precondition(samples.first == 0 && samples.last == 1 && (11...14).contains(samples.count))
        precondition(pace.sample(1000,at:2) == nil)
        var instant = CloudProgressPace()
        precondition(instant.sample(23,at:1) == 0.023)
        precondition(instant.sample(650,at:1.001) == nil)
        precondition(instant.sample(1000,at:1.002) == 1)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        try Data("fixture".utf8).write(to:path)
        defer { try? FileManager.default.removeItem(at:path) }
        let file = try CloudPayload(path,type:.png,name:"hello world",created:Date(timeIntervalSince1970:1783167300))
        precondition(!CloudHost.imgbb.accepts(.gif) && !CloudHost.imgbb.accepts(.mp4))
        precondition(!CloudOptions().active && !CloudOptions().publicRead && !CloudOptions().remember)
        let unused = UploadStub([])
        await check(.setup) { _ = try await CloudTransfer(file:file,options:.init(),auth:.init()).run(http:unused.http) }
        let calls = await unused.list
        precondition(calls.isEmpty)
        var settings = CloudOptions()
        settings.active = true;settings.host = .imgbb;settings.lifetime = 3600
        let spec = CloudTransfer(file:file,options:settings,auth:.init(imageKey:"fixture-key"))
        let link = #"{"success":true,"data":{"url":"https://i.ibb.co/test/sample.png"}}"#
        let images = UploadStub([.init(status:429),response(link)])
        await check(.timeout) { _ = try await spec.run(http:unused.http) }
        await check(.server(429)) { _ = try await spec.run(http:images.http) }
        let out = try await spec.run(http:images.http)
        precondition(out.url.host == "i.ibb.co")
        let posted = await images.list
        precondition(posted.count == 2 && posted.last!.url.query == nil && posted.last!.action == "POST")
        precondition(String(decoding:posted.last!.data!,as:UTF8.self).contains("3600"))
        try await s3(file)
        try await drive(file)
        print("CloudTests passed. Fake uploads only: offline, limits, timeout, retry, sign-in state, Drive isolation, S3 encoding and denied visibility")
    }
}
