import Foundation
import Security
import Testing
@testable import DahliaNative

@Test func modelKeyAccountsReadOnlyProviderNamesFromTheAppService() throws {
    let names = try ModelKeyAccounts.names { query, result in
        let parameters = query as NSDictionary
        #expect(parameters[kSecClass] as? String == kSecClassGenericPassword as String)
        #expect(parameters[kSecAttrService] as? String == "local.dahlia.electrobun.pi")
        #expect(parameters[kSecReturnAttributes] as? Bool == true)
        #expect(parameters[kSecReturnData] == nil)
        #expect(parameters[kSecMatchLimit] as? String == kSecMatchLimitAll as String)
        result?.pointee = [[kSecAttrAccount as String: "fixture", kSecAttrLabel as String: "ignored"]] as NSArray
        return errSecSuccess
    }
    #expect(names == ["fixture"])
    #expect(try ModelKeyAccounts.names { _, _ in errSecItemNotFound }.isEmpty)
    #expect(throws: NSError.self) {
        try ModelKeyAccounts.names { _, _ in errSecInteractionNotAllowed }
    }
}

@Test func modelKeyAccountsLimitEnumerationToTheDevelopmentProfile() throws {
    let names = try ModelKeyAccounts.names(profile: "0123456789abcdef") { query, _ in
        let parameters = query as NSDictionary
        #expect(parameters[kSecAttrService] as? String == "local.dahlia.electrobun.pi.dev.0123456789abcdef")
        return errSecItemNotFound
    }
    #expect(names.isEmpty)
    #expect(throws: NSError.self) {
        try ModelKeyAccounts.names(profile: "invalid") { _, _ in errSecSuccess }
    }
}
