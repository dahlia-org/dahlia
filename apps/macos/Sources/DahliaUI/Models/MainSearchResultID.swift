import Foundation

package enum MainSearchResultID: Hashable {
    case meeting(UUID)
    case screenshot(UUID)
    case project(UUID)
    case chat(String)
}
