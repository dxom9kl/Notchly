import Foundation

struct CloudTransfer:Sendable {
    let file:CloudPayload
    let options:CloudOptions
    let auth:CloudAuth
    func validate() throws {
        guard options.active else { throw CloudError.setup }
        guard options.host.accepts(file.type) else { throw CloudError.media }
        switch options.host {
        case .imgbb:
            guard file.size<=32_000_000 else { throw CloudError.format }
            guard CloudPath.token(auth.imageKey) else { throw CloudError.credentials }
            guard options.lifetime == 0 || (60...15_552_000).contains(options.lifetime) else { throw CloudError.setup }
        case .drive:
            guard CloudDrive.validClient(auth.clientID),CloudPath.token(auth.refresh) else { throw CloudError.account }
            guard CloudPath.segment(options.folder),options.folder.utf8.count<=240 else { throw CloudError.setup }
        case .s3:
            let target = try CloudS3(options,file:file)
            guard auth.service == target.service,CloudPath.token(auth.access),CloudPath.token(auth.secret) else {
                throw CloudError.credentials
            }
        }
    }
    func run(http:CloudHTTP = .shared,progress:@escaping CloudProgress = { _ in }) async throws -> CloudResult {
        try Task.checkCancellation()
        try validate()
        guard let state = try? CloudPayload(file.file,type:file.type),state.size == file.size else { throw CloudError.changed }
        let result:CloudResult
        progress(0)
        let report:CloudProgress = { t in progress(0.025+0.94*min(1,max(0,t))) }
        switch options.host {
        case .imgbb:result = try await image(http,report)
        case .drive:result = try await CloudDrive.send(file,options:options,auth:auth,http:http,progress:report)
        case .s3:result = try await CloudS3(options,file:file).send(file,auth:auth,http:http,progress:report)
        }
        try Task.checkCancellation()
        progress(1)
        return result
    }
    private func image(_ http:CloudHTTP,_ update:@escaping CloudProgress) async throws -> CloudResult {
        struct Result:Decodable {
            struct Item:Decodable { let url:String }
            let success:Bool
            let data:Item
        }
        let boundary = "Notchly"+UUID().uuidString
        var request = URLRequest(url:URL(string:"https://api.imgbb.com/1/upload")!)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary="+boundary,forHTTPHeaderField:"Content-Type")
        func field(_ name:String,_ value:String) -> Data {
            Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        var data = field("key",auth.imageKey)
        if options.lifetime>0 { data.append(field("expiration",String(options.lifetime))) }
        data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"upload.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        data.append(try Data(contentsOf:file.file,options:.mappedIfSafe))
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let response = try await http.send(request,body:.bytes(data),progress:update)
        let result = try response.parse(Result.self)
        guard result.success,let link = URL(string:result.data.url),CloudPath.https(link),
              link.host == "i.ibb.co" || link.host == "ibb.co" else { throw CloudError.reply }
        return CloudResult(url:link,auth:auth)
    }
}
