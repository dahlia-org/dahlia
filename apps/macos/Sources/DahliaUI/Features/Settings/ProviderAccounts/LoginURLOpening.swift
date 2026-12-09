import Foundation

@MainActor
package protocol LoginURLOpening {
    func open(_ url: URL) -> Bool
}
