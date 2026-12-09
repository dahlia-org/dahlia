import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension LiveCanvasTranscript {
    /// The input with each `<screenshot>` line's image attached, resized for AI input.
    /// One that cannot be read is left out.
    static func attachingScreenshots(
        _ inputs: [AgentInput],
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider()
    ) async -> [AgentInput] {
        var result = inputs
        let ids = inputs.compactMap(\.textValue).flatMap { $0.split(separator: "\n") }.compactMap { line -> String? in
            guard line.hasPrefix("<screenshot id=\""), line.hasSuffix("\"/>") else { return nil }
            return String(line.dropFirst("<screenshot id=\"".count).dropLast("\"/>".count))
        }
        for id in ids {
            guard let uuid = try? TypeID.decode(id, as: .attachment),
                  let content = try? await contentProvider.content(id: uuid),
                  let image = CGImageDecoder.decode(content.data, maxPixelSize: ImageEncoder.aiInputMaximumLongEdge),
                  let encoded = ImageEncoder.encode(image) else { continue }
            let mimeType = ImageEncoder.mimeType(for: encoded) ?? "image/webp"
            result += [.imageMetadata("<screenshot id=\"\(id)\"/>"), .imageDataURI("data:\(mimeType);base64,\(encoded.base64EncodedString())")]
        }
        return result
    }

}
