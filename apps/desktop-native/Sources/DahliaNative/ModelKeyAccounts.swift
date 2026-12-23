import Foundation
import Security

enum ModelKeyAccounts {
    static func names(
        profile: String? = nil,
        matching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    ) throws -> [String] {
        var service = "local.dahlia.electrobun.pi"
        if let profile {
            guard profile.wholeMatch(of: /[a-f0-9]{16}/) != nil else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecParam))
            }
            service += ".dev.\(profile)"
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        let status = matching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let entries = result as? [[String: Any]] else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return entries.compactMap { $0[kSecAttrAccount as String] as? String }
    }
}
