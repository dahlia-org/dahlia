import DahliaAI
import DahliaFoundation
import Foundation

/// Stateless image preparation runs off MainActor without a shared actor serializing unrelated chats.
package enum ChatImageProcessor {
    @concurrent
    package static func process(_ data: Data) async -> ChatImageAttachment? {
        attachment(data)
    }

    @concurrent
    package static func process(_ dataItems: [Data]) async -> [ChatImageAttachment?] {
        dataItems.map(attachment)
    }

    @concurrent
    package static func process(_ urls: [URL]) async -> [ChatImageAttachment?] {
        urls.map { url in
            if let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               fileSize > ChatImageAttachment.maximumInputByteCount {
                return nil
            }
            guard let data = try? Data(contentsOf: url) else { return nil }
            return attachment(data)
        }
    }

    private static func attachment(_ data: Data) -> ChatImageAttachment? {
        guard data.count <= ChatImageAttachment.maximumInputByteCount,
              let resized = ImageEncoder.resizedIfPossible(
                  data,
                  maxLongEdge: ImageEncoder.aiInputMaximumLongEdge
              ), let mimeType = ImageEncoder.mimeType(for: resized) else { return nil }
        return ChatImageAttachment(data: resized, mimeType: mimeType)
    }
}
