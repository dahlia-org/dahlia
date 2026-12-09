import CoreTransferable
import Foundation
import UniformTypeIdentifiers

package struct ChatTransferImage: Transferable, Sendable {
    package let data: Data

    package static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            Self(data: data)
        }
    }

    package init(data: Data) {
        self.data = data
    }
}
