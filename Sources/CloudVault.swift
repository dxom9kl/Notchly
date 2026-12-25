import Foundation
import Security

/// Dedicated optional record, separate from agent tokens and Sparkle.
/// Never consulted by default, by a test preview or by background tasks.
enum CloudVault {
    private static var item:[CFString:Any] {
        [kSecClass:kSecClassGenericPassword,
         kSecAttrService:(Bundle.main.bundleIdentifier ?? "Notchly")+".studio.transfers",
         kSecAttrAccount:"destinations.v1",kSecAttrSynchronizable:false]
    }
    static func unlock() throws -> CloudAuth {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result:CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary,&result)
        guard status == errSecSuccess,let data = result as? Data,
              let auth = try? JSONDecoder().decode(CloudAuth.self,from:data) else { throw CloudError.storage }
        return auth
    }
    static func store(_ value:CloudAuth?) throws {
        guard let value else {
            let code = SecItemDelete(item as CFDictionary)
            if code != errSecSuccess && code != errSecItemNotFound { throw CloudError.storage }
            return
        }
        let secret = try JSONEncoder().encode(value)
        let attributes:[CFString:Any] = [kSecValueData:secret,kSecAttrLabel:"Notchly Studio",
                                         kSecAttrAccessible:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary,attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(attributes) { _,next in next } as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw CloudError.storage }
    }
}
