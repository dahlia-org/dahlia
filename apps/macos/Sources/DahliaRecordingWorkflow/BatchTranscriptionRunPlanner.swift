@preconcurrency import AVFoundation
import DahliaCapture
import DahliaFoundation
import Foundation

package enum BatchTranscriptionRunPlanner {
    package typealias AudioFormatProvider = (RecordingAudioStore.VerifiedSegment) throws -> AVAudioFormat

    package struct Candidate {
        package let slice: BatchSpeechAudioSlice
        package let localeIdentifier: String
        package let source: RecordingAudioSource
        package let recordingSessionId: UUID
        package let sessionOffsetSeconds: TimeInterval
        package let audioFormat: AVAudioFormat
        package let fileIndex: Int

        package var endOffsetSeconds: TimeInterval {
            sessionOffsetSeconds + Double(slice.frameCount) / audioFormat.sampleRate
        }

        package init(
            slice: BatchSpeechAudioSlice,
            localeIdentifier: String,
            source: RecordingAudioSource,
            recordingSessionId: UUID,
            sessionOffsetSeconds: TimeInterval,
            audioFormat: AVAudioFormat,
            fileIndex: Int
        ) {
            self.slice = slice
            self.localeIdentifier = localeIdentifier
            self.source = source
            self.recordingSessionId = recordingSessionId
            self.sessionOffsetSeconds = sessionOffsetSeconds
            self.audioFormat = audioFormat
            self.fileIndex = fileIndex
        }
    }

    package static func manualRuns(
        verifiedSegments: [RecordingAudioStore.VerifiedSegment],
        recordingStartTime: Date,
        audioFormatProvider: AudioFormatProvider = {
            try AVAudioFile(forReading: $0.url).processingFormat
        }
    ) throws -> [BatchTranscriptionRun] {
        let candidates = try verifiedSegments.enumerated().flatMap { fileIndex, verified in
            let audioFormat = try audioFormatProvider(verified)
            return try verified.ranges.compactMap { range -> Candidate? in
                guard let frameCount = range.frameCount,
                      range.startFrame >= 0,
                      frameCount >= 0,
                      audioFormat.sampleRate > 0 else {
                    throw BatchSpeechTranscriberError.invalidAudioRange
                }
                guard frameCount > 0 else { return nil }
                return Candidate(
                    slice: BatchSpeechAudioSlice(
                        audioURL: verified.url,
                        startFrame: range.startFrame,
                        frameCount: frameCount
                    ),
                    localeIdentifier: range.localeIdentifier,
                    source: verified.segment.source,
                    recordingSessionId: verified.segment.recordingSessionId,
                    sessionOffsetSeconds: range.sessionOffsetSeconds,
                    audioFormat: audioFormat,
                    fileIndex: fileIndex
                )
            }
        }

        return runs(candidates: candidates, recordingStartTime: recordingStartTime)
    }

    package static func runs(
        candidates: [Candidate],
        recordingStartTime: Date
    ) -> [BatchTranscriptionRun] {
        let candidates = candidates.sorted { lhs, rhs in
            if lhs.source == rhs.source {
                return lhs.sessionOffsetSeconds < rhs.sessionOffsetSeconds
            }
            return sourceOrder(lhs.source) < sourceOrder(rhs.source)
        }
        var grouped: [[Candidate]] = []
        for candidate in candidates {
            if let previous = grouped.last?.last,
               canJoin(previous, candidate) {
                grouped[grouped.count - 1].append(candidate)
            } else {
                grouped.append([candidate])
            }
        }
        return grouped.map { candidates in
            let first = candidates[0]
            return BatchTranscriptionRun(
                slices: candidates.map(\.slice),
                sliceFileIndices: candidates.map(\.fileIndex),
                localeIdentifier: first.localeIdentifier,
                source: first.source,
                recordingSessionId: first.recordingSessionId,
                recordingStartTime: recordingStartTime,
                sessionOffsetSeconds: first.sessionOffsetSeconds,
                fileIndices: Array(Set(candidates.map(\.fileIndex))).sorted()
            )
        }
    }

    private static func canJoin(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        guard lhs.recordingSessionId == rhs.recordingSessionId,
              lhs.source == rhs.source,
              lhs.localeIdentifier == rhs.localeIdentifier,
              lhs.audioFormat == rhs.audioFormat else {
            return false
        }
        let tolerance = 1 / lhs.audioFormat.sampleRate
        return abs(lhs.endOffsetSeconds - rhs.sessionOffsetSeconds) <= tolerance
    }

    private static func sourceOrder(_ source: RecordingAudioSource) -> Int {
        switch source {
        case .microphone: 0
        case .system: 1
        }
    }
}
