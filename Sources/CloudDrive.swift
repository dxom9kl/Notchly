import Foundation

enum CloudDrive {
    static let scope = "https://www.googleapis.com/auth/drive.file"
    struct Authorization:Sendable {
        let code:String
        let verifier:String
        let redirect:String
    }
    struct Login:Decodable {
        var access_token:String
        var refresh_token:String?
    }
    struct Entry:Decodable {
        let id:String
        var webViewLink:String?
        var name:String?
        var appProperties:[String:String]?
    }
    struct Folders:Decodable { let files:[Entry] }

    static func login(_ auth:CloudAuth,http:CloudHTTP,authorization:Authorization? = nil) async throws -> Login {
        guard validClient(auth.clientID) else { throw CloudError.credentials }
        var form = [("client_id",auth.clientID)]
        if !auth.clientSecret.isEmpty { form.append(("client_secret",auth.clientSecret)) }
        if let proof = authorization {
            form += [("grant_type","authorization_code"),("code",proof.code),("redirect_uri",proof.redirect),("code_verifier",proof.verifier)]
        } else {
            guard CloudPath.token(auth.refresh) else { throw CloudError.account }
            form += [("grant_type","refresh_token"),("refresh_token",auth.refresh)]
        }
        var request = URLRequest(url:URL(string:"https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let reply = try await http.send(request,body:.bytes(Data(CloudPath.query(form).utf8)))
        if [400,401,403].contains(reply.status) { throw CloudError.account }
        let login = try reply.parse(Login.self)
        guard CloudPath.token(login.access_token) else { throw CloudError.account }
        return login
    }
    static func validClient(_ value:String) -> Bool {
        value.hasSuffix(".apps.googleusercontent.com") && value.utf8.count<=300 &&
        value.unicodeScalars.allSatisfy(CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains)
    }
    static func request(_ url:URL,_ method:String,_ bearer:String,json:Bool = false) -> URLRequest {
        var request = URLRequest(url:url)
        request.httpMethod = method
        request.setValue("Bearer "+bearer,forHTTPHeaderField:"Authorization")
        if json { request.setValue("application/json; charset=UTF-8",forHTTPHeaderField:"Content-Type") }
        return request
    }
    private static func validID(_ id:String) -> Bool {
        !id.isEmpty && id.utf8.count<500 && id.unicodeScalars.allSatisfy(
            CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains)
    }

    /// Only use a directory created by this app, even when the user already
    /// has an unrelated folder with the chosen name.
    private static func folder(_ options:CloudOptions,_ auth:CloudAuth,key:String,http:CloudHTTP) async throws -> String {
        let folder = options.folder
        let escaped = folder.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"'",with:"\\'")
        let kind = "application/vnd.google-apps.folder"
        let filter = "trashed=false and mimeType='\(kind)' and name='\(escaped)' and appProperties has { key='notchlyStudio' and value='1' }"
        let base = "https://www.googleapis.com/drive/v3/files"
        let query = CloudPath.query([("spaces","drive"),("q",filter),("fields","files(id,name,appProperties)"),("pageSize","100")])
        guard let list = URL(string:base+"?"+query) else { throw CloudError.setup }
        let reply = try await http.send(request(list,"GET",key))
        let available = try reply.parse(Folders.self).files.filter {
            validID($0.id) && $0.name == folder && $0.appProperties?["notchlyStudio"] == "1"
        }
        if let previous = available.first(where:{ $0.id == auth.directoryID }) ?? available.first { return previous.id }
        let details:[String:Any] = ["name":folder,"mimeType":kind,"appProperties":["notchlyStudio":"1"]]
        let json = try JSONSerialization.data(withJSONObject:details)
        let response = try await http.send(request(URL(string:base+"?fields=id")!,"POST",key,json:true),body:.bytes(json))
        let created = try response.parse(Entry.self)
        guard validID(created.id) else { throw CloudError.reply }
        return created.id
    }

    static func send(_ file:CloudPayload,options:CloudOptions,auth:CloudAuth,http:CloudHTTP,
                     progress:@escaping CloudProgress) async throws -> CloudResult {
        guard CloudPath.segment(options.folder),options.folder.utf8.count<=240 else { throw CloudError.setup }
        let token = try await login(auth,http:http)
        let parent = try await folder(options,auth,key:token.access_token,http:http)
        let target = URL(string:"https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id%2CwebViewLink")!
        var start = request(target,"POST",token.access_token,json:true)
        start.setValue(file.type.mime,forHTTPHeaderField:"X-Upload-Content-Type")
        start.setValue(String(file.size),forHTTPHeaderField:"X-Upload-Content-Length")
        let meta:[String:Any] = ["name":file.name,"parents":[parent]]
        let json = try JSONSerialization.data(withJSONObject:meta)
        let session = try await http.send(start,body:.bytes(json))
        try session.ok()
        guard let location = session.location,let url = URL(string:location),CloudPath.https(url),
              ["www.googleapis.com","content.googleapis.com"].contains(url.host?.lowercased() ?? ""),
              url.port == nil || url.port == 443,url.path.hasPrefix("/upload/drive/v3/files"),
              URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.contains(where:{
                  $0.name == "upload_id" && !($0.value ?? "").isEmpty
              }) == true else { throw CloudError.reply }
        var put = request(url,"PUT",token.access_token)
        put.setValue(file.type.mime,forHTTPHeaderField:"Content-Type")
        let response = try await http.send(put,body:.file(file.file),progress:progress)
        let created = try response.parse(Entry.self)
        guard validID(created.id) else { throw CloudError.reply }
        let result:URL
        if let raw = created.webViewLink,let value = URL(string:raw),CloudPath.https(value),
           value.host?.lowercased() == "drive.google.com",value.path.hasPrefix("/file/d/") {
            result = value
        } else {
            guard let url = URL(string:"https://drive.google.com/file/d/"+created.id+"/view") else { throw CloudError.reply }
            result = url
        }
        var account = auth
        account.directoryID = parent;account.directoryName = options.folder
        if let refresh = token.refresh_token,CloudPath.token(refresh) { account.refresh = refresh }
        return CloudResult(url:result,auth:account)
    }
}
