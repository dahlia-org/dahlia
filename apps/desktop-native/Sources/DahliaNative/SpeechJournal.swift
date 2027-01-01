import Foundation
import Synchronization

final class SpeechJournal: Sendable {
    private struct Entry: Encodable {
        let sequence: Int
        let line: TranscriptLine
    }

    private struct State {
        var count = 0
        var closed = false
        var incomplete = false
        var unavailable = false
    }

    private let file: FileHandle
    private let writeData: @Sendable (FileHandle, Data) throws -> Void
    private let state = Mutex(State())

    init(url: URL, writeData: @escaping @Sendable (FileHandle, Data) throws -> Void = { try $0.write(contentsOf: $1) }) throws {
        self.writeData = writeData
        try Data().write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forWritingTo: url)
    }

    func append(_ line: TranscriptLine) throws {
        try state.withLock { state in
            guard !state.closed else { throw NativeError("発話記録は終了しています。") }
            let sequence = state.count + 1
            do {
                try write(Entry(sequence: sequence, line: line))
                state.count = sequence
            } catch {
                state.incomplete = true
                throw error
            }
        }
    }

    func markUnavailable() {
        state.withLock { $0.unavailable = true }
    }

    func markIncomplete() {
        state.withLock { $0.incomplete = true }
    }

    func finish() throws {
        try state.withLock { state in
            state.closed = true
            // An unsealed journal lets recovery keep the verified prefix and flag the interruption.
            // Missing assets before any recognition leave an intact audio-only recording.
            if !state.incomplete && (!state.unavailable || state.count == 0) { try write(["count": state.count]) }
            try file.synchronize()
            try file.close()
        }
    }

    private func write(_ entry: some Encodable) throws {
        var data = try JSONEncoder().encode(entry)
        data.append(10)
        try writeData(file, data)
    }
}
