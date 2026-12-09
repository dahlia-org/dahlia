import Foundation

package struct RecordingArchiveManifest: Codable, Sendable, Equatable {
    package struct Range: Codable, Sendable, Equatable {
        package let startFrame: Int64
        package let frameCount: Int64
        package let sessionOffsetSeconds: Double
        package let localeIdentifier: String
        package init(
            startFrame: Int64,
            frameCount: Int64,
            sessionOffsetSeconds: Double,
            localeIdentifier: String
        ) {
            self.startFrame = startFrame
            self.frameCount = frameCount
            self.sessionOffsetSeconds = sessionOffsetSeconds
            self.localeIdentifier = localeIdentifier
        }
    }

    package let sampleRate: Int
    package let frameCount: Int64
    package let ranges: [Range]
    package init(
        sampleRate: Int,
        frameCount: Int64,
        ranges: [Range]
    ) {
        self.sampleRate = sampleRate
        self.frameCount = frameCount
        self.ranges = ranges
    }

}

package struct RecordingArchivedAudio: Codable, Sendable {
    package let contentType: String
    package let size: Int64
    package let checksum: String
    package let contentURL: String
    package let manifest: RecordingArchiveManifest
    package enum CodingKeys: String, CodingKey {
        case contentType = "content_type"
        case size, checksum, contentURL, manifest
    }

    package init(
        contentType: String,
        size: Int64,
        checksum: String,
        contentURL: String,
        manifest: RecordingArchiveManifest
    ) {
        self.contentType = contentType
        self.size = size
        self.checksum = checksum
        self.contentURL = contentURL
        self.manifest = manifest
    }

}
