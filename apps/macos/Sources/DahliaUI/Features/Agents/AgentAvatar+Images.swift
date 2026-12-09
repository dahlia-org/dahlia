import AppKit
import DahliaFoundation

package extension AgentAvatar {
    @MainActor private static var images: [String: NSImage] = [:]

    @MainActor static func image(_ avatar: String, resources: ResourceLocator) -> NSImage? {
        let id = mascotID(avatar)
        let cacheKey = (resources.bundle?.bundleURL.path ?? "") + ":" + id
        if let image = images[cacheKey] { return image }
        let image = resources.url(forResource: "AgentMascot" + id, withExtension: "webp").flatMap(NSImage.init(contentsOf:))
        images[cacheKey] = image
        return image
    }
}
