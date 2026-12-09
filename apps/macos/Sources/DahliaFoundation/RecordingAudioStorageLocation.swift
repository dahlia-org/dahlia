import Foundation

/// CAFがアプリ管理領域とWorkspaceのどちらにあるかを表す。
package enum RecordingAudioStorageLocation: String, Codable, CaseIterable {
    case managed
    case workspace = "vault"
}
