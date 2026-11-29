import DahliaRuntimeSupport
import Foundation

actor ChatImageProcessor {
    static let shared = ChatImageProcessor()

    func process(_ data: Data) -> ChatImageAttachment? {
        guard data.count <= ChatImageAttachment.maximumInputByteCount,
              let resized = ImageEncoder.resizedIfPossible(
                  data,
                  maxLongEdge: ImageEncoder.aiInputMaximumLongEdge
              ), let mimeType = ImageEncoder.mimeType(for: resized) else { return nil }
        return ChatImageAttachment(data: resized, mimeType: mimeType)
    }

    func process(_ dataItems: [Data]) -> [ChatImageAttachment?] {
        dataItems.map { process($0) }
    }

    func process(_ url: URL) -> ChatImageAttachment? {
        if let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           fileSize > ChatImageAttachment.maximumInputByteCount {
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return process(data)
    }

    func process(_ urls: [URL]) -> [ChatImageAttachment?] {
        urls.map { process($0) }
    }
}
