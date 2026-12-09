import AppKit

package extension AgentAvatar {
    @MainActor private static var images: [String: NSImage] = [:]

    @MainActor static func image(_ avatar: String) -> NSImage? {
        let id = mascotID(avatar)
        if let image = images[id] { return image }
        let image = Bundle.appModule.url(forResource: "AgentMascot" + id, withExtension: "webp").flatMap(NSImage.init(contentsOf:))
        images[id] = image
        return image
    }
}
