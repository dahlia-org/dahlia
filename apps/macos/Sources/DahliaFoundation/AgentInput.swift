import Foundation

package enum AgentInput: Codable, Equatable, Sendable {
    case text(String)
    case imageMetadata(String)
    case imageDataURI(String)

    package var isImage: Bool {
        if case .imageDataURI = self { true } else { false }
    }

    package var isImageRelated: Bool {
        switch self {
        case .imageMetadata, .imageDataURI: true
        case .text: false
        }
    }

    package var textValue: String? {
        switch self {
        case let .text(text), let .imageMetadata(text): text
        case .imageDataURI: nil
        }
    }
}
