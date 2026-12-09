import Foundation

/// View 層で使用するタグの表示情報。
package struct TagInfo: Equatable, Hashable {
    package let name: String
    package let colorHex: String

    package init(
        name: String,
        colorHex: String
    ) {
        self.name = name
        self.colorHex = colorHex
    }
}
