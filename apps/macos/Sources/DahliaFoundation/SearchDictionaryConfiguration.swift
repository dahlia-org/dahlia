import Foundation

public struct SearchDictionaryConfiguration: Equatable, Sendable {
    public var dictionaryPath: String?
    public var userDictionaryPath: String?
    public var userDictionaryName: String?

    public init(dictionaryPath: String? = nil, userDictionaryPath: String? = nil, userDictionaryName: String? = nil) {
        self.dictionaryPath = dictionaryPath
        self.userDictionaryPath = userDictionaryPath
        self.userDictionaryName = userDictionaryName
    }

}
