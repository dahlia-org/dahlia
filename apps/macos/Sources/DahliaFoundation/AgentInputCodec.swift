import Foundation

package enum AgentInputCodec {
    package static func prompt(_ inputs: [AgentInput]) -> [String: JSONValue] {
        var texts: [String] = []
        var images: [JSONValue] = []
        for input in inputs {
            switch input {
            case let .text(text):
                texts.append(text)
            case let .imageMetadata(text):
                texts.append("[Attached image \(images.count + 1)] \(text)")
            case let .imageDataURI(uri):
                guard let image = piImage(dataURI: uri) else { continue }
                images.append(image)
            }
        }
        var prompt: [String: JSONValue] = ["message": .string(texts.joined(separator: "\n\n"))]
        if !images.isEmpty { prompt["images"] = .array(images) }
        return prompt
    }

    package static func piImage(dataURI: String) -> JSONValue? {
        guard dataURI.hasPrefix("data:"),
              let comma = dataURI.firstIndex(of: ","),
              case let header = dataURI[dataURI.index(dataURI.startIndex, offsetBy: 5) ..< comma],
              header.hasSuffix(";base64")
        else { return nil }
        return .object([
            "type": .string("image"),
            "data": .string(String(dataURI[dataURI.index(after: comma)...])),
            "mimeType": .string(String(header.dropLast(";base64".count))),
        ])
    }

    package static func textJoined(_ inputs: [AgentInput]) -> [AgentInput] {
        let text = inputs.compactMap { input -> String? in
            if case let .text(text) = input { return text }
            return nil
        }.joined(separator: "\n")
        return [.text(text)] + inputs.filter(\.isImageRelated)
    }
}
