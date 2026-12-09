import DahliaFoundation
import Foundation
import GRDB

package struct FileRecord: Codable, Sendable {
    package var id: UUID
    package var workspaceId: UUID
    package var uri: String?
    package var offset: Int64 = 0
    package var size: Int64
    package var contentType: String
    package var checksum: String
    package var name: String
    package var metadata: FileStorageMetadata
    package var createdAt: Date
    package var updatedAt: Date
    package var localReference: String?
    package var remoteReference: String?

    package enum CodingKeys: String, CodingKey {
        case workspaceId = "workspace_id"
        case id, uri, offset, size, checksum, name, metadata, createdAt, updatedAt, localReference, remoteReference
        case contentType = "content_type"
    }

    package var contentHash: String { String(checksum.dropFirst(8)) }

    package init(
        id: UUID,
        workspaceId: UUID,
        uri: String? = nil,
        offset: Int64 = 0,
        size: Int64,
        contentType: String,
        checksum: String,
        name: String,
        metadata: FileStorageMetadata,
        createdAt: Date,
        updatedAt: Date,
        localReference: String? = nil,
        remoteReference: String? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.uri = uri
        self.offset = offset
        self.size = size
        self.contentType = contentType
        self.checksum = checksum
        self.name = name
        self.metadata = metadata
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.localReference = localReference
        self.remoteReference = remoteReference
    }
}

extension FileRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "files"
}
