import Foundation
import CryptoKit

struct CloudS3 {
    let options:CloudOptions
    let upload:URL
    let result:URL
    let host:String
    let service:String

    init(_ options:CloudOptions,file:CloudPayload) throws {
        let region = options.region
        let valid = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyz0123456789-")
        guard (1...64).contains(region.count),region.unicodeScalars.allSatisfy(valid.contains),
              !region.hasPrefix("-"),!region.hasSuffix("-") else { throw CloudError.setup }
        let bucket = options.bucket
        let bucketChars = valid.union(CharacterSet(charactersIn:"."))
        guard (3...63).contains(bucket.count),bucket.unicodeScalars.allSatisfy(bucketChars.contains),
              bucket.components(separatedBy:".").allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") }),
              !(options.virtualHost && bucket.contains(".")) else { throw CloudError.setup }
        let endpoint = options.endpoint.isEmpty ? "https://s3.\(region).amazonaws.com":options.endpoint
        guard let url = URL(string:endpoint),CloudPath.https(url),url.query == nil,
              let base = url.host?.lowercased(),var comp = URLComponents(url:url,resolvingAgainstBaseURL:false)
        else { throw CloudError.setup }
        comp.host = options.virtualHost ? bucket+"."+base:base
        guard let serviceHost = comp.host else { throw CloudError.setup }
        host = serviceHost+(comp.port.flatMap { $0 == 443 ? nil:":\($0)" } ?? "")
        self.service = Self.binding(options)
        let prefix = try Self.prefix(options.prefix,at:file.created)
        let name = prefix+[file.name]
        let inside = try Self.components(url.path)
        let path = inside+(options.virtualHost ? []:[bucket])+name
        comp.percentEncodedPath = "/"+path.map(CloudPath.encoded).joined(separator:"/")
        guard let upload = comp.url,CloudPath.https(upload),comp.percentEncodedPath.utf8.count<=2400,
              name.joined(separator:"/").utf8.count<=1024 else { throw CloudError.setup }
        self.upload = upload
        if options.base.isEmpty { result = upload }
        else {
            guard let target = URL(string:options.base),CloudPath.https(target),target.query == nil,
                  var parts = URLComponents(url:target,resolvingAgainstBaseURL:false) else { throw CloudError.setup }
            let path = try Self.components(target.path)+name
            parts.percentEncodedPath = "/"+path.map(CloudPath.encoded).joined(separator:"/")
            guard let url = parts.url else { throw CloudError.setup }
            result = url
        }
        self.options = options
    }
    static func binding(_ options:CloudOptions) -> String {
        [options.endpoint,options.region,options.bucket,options.virtualHost ? "host":"path"].joined(separator:"\n")
    }
    private static func components(_ text:String) throws -> [String] {
        let pieces = text.split(separator:"/").map(String.init)
        guard pieces.allSatisfy(CloudPath.segment) else { throw CloudError.setup }
        return pieces
    }
    static func prefix(_ template:String,at date:Date) throws -> [String] {
        guard template.utf8.count<=1024 else { throw CloudError.setup }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT:0);formatter.locale = Locale(identifier:"en_US_POSIX")
        var text = template
        for token in ["yyyy","MM","dd","HH","yyyy-MM-dd"] {
            formatter.dateFormat = token
            text = text.replacingOccurrences(of:"{"+token+"}",with:formatter.string(from:date))
        }
        guard !text.contains("{"),!text.contains("}") else { throw CloudError.setup }
        return try components(text)
    }
    static func hex<T:Sequence>(_ value:T) -> String where T.Element == UInt8 {
        value.map { String(format:"%02x",$0) }.joined()
    }
    private static func hash(_ file:CloudPayload) throws -> String {
        let handle = try FileHandle(forReadingFrom:file.file)
        defer { try? handle.close() }
        var hash = SHA256()
        var length:Int64 = 0
        while let data = try handle.read(upToCount:1_048_576),!data.isEmpty {
            try Task.checkCancellation()
            length += Int64(data.count);hash.update(data:data)
        }
        guard length == file.size else { throw CloudError.changed }
        return hex(hash.finalize())
    }

    // AWS Signature Version 4 for one HTTPS PutObject request. Do not
    // forward the signed request or an ACL change to a redirected host.
    func request(_ file:CloudPayload,auth:CloudAuth,now:Date) throws -> URLRequest {
        guard auth.service == service,CloudPath.token(auth.access),CloudPath.token(auth.secret),
              !auth.access.contains("/"),auth.session.isEmpty || CloudPath.token(auth.session)
        else { throw CloudError.credentials }
        guard file.size<=5*1024*1024*1024 else { throw CloudError.format }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX");formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stamp = formatter.string(from:now),date = String(stamp.prefix(8))
        let sha = try Self.hash(file)
        var headers = ["content-type":file.type.mime,"host":host,"x-amz-content-sha256":sha,"x-amz-date":stamp]
        if options.publicRead { headers["x-amz-acl"] = "public-read" }
        if !auth.session.isEmpty { headers["x-amz-security-token"] = auth.session }
        let keys = headers.keys.sorted()
        let signed = keys.joined(separator:";")
        let lines = keys.map { $0+":"+(headers[$0] ?? "")+"\n" }.joined()
        guard let uri = URLComponents(url:upload,resolvingAgainstBaseURL:false)?.percentEncodedPath else { throw CloudError.setup }
        let canonical = ["PUT",uri,"",lines,signed,sha].joined(separator:"\n")
        let scope = date+"/"+options.region+"/s3/aws4_request"
        let text = ["AWS4-HMAC-SHA256",stamp,scope,Self.hex(SHA256.hash(data:Data(canonical.utf8)))].joined(separator:"\n")
        func mac(_ key:Data,_ value:String) -> Data {
            Data(HMAC<SHA256>.authenticationCode(for:Data(value.utf8),using:SymmetricKey(data:key)))
        }
        let day = mac(Data(("AWS4"+auth.secret).utf8),date)
        let key = mac(mac(mac(day,options.region),"s3"),"aws4_request")
        let signature = Self.hex(mac(key,text))
        var request = URLRequest(url:upload)
        request.httpMethod = "PUT"
        for (field,value) in headers where field != "host" { request.setValue(value,forHTTPHeaderField:field) }
        request.setValue("AWS4-HMAC-SHA256 Credential=\(auth.access)/\(scope), SignedHeaders=\(signed), Signature=\(signature)",
                         forHTTPHeaderField:"Authorization")
        return request
    }
    func send(_ file:CloudPayload,auth:CloudAuth,http:CloudHTTP,progress:@escaping CloudProgress) async throws -> CloudResult {
        let request = try request(file,auth:auth,now:.now)
        let response = try await http.send(request,body:.file(file.file),progress:progress)
        try response.ok()
        return CloudResult(url:result,auth:auth)
    }
}
