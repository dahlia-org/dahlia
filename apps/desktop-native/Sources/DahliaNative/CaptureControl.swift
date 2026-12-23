import Foundation

struct InputChange: Decodable, Sendable, Equatable {
    let revision: String
    let source: RecordingSource
    let enabled: Bool
    let microphone: String?

    var isValid: Bool {
        guard UUID(uuidString: revision) != nil, source != .both else { return false }
        if source == .mic, enabled {
            guard let microphone else { return false }
            return microphone.utf16.count <= 1024 && !microphone.contains("\0")
        }
        return microphone == nil
    }

    func report(applied: Bool) {
        RecordingOutput.send(["source": source.rawValue, "revision": revision, "status": applied ? "changed" : "rejected"])
    }
}

extension CaptureInputs {
    enum Command: Sendable {
        case resume(RecordingSource)
        case change(InputChange)
        case captions(CaptionChange)
        case stop(Error?)
        case began(Range)
        case ended(Range, RecordingPosition, String?)
    }

    static func listen(_ commands: AsyncStream<Command>.Continuation) {
        DispatchQueue.global().async {
            do {
                let input = FileHandle.standardInput
                while let byte = try input.read(upToCount: 1)?.first {
                    switch byte {
                    case UInt8(ascii: "m"): commands.yield(.resume(.mic))
                    case UInt8(ascii: "s"): commands.yield(.resume(.system))
                    case UInt8(ascii: "{"):
                        var data = Data([byte])
                        while true {
                            guard let next = try input.read(upToCount: 1)?.first else {
                                commands.yield(.stop(nil))
                                return
                            }
                            if next == 10 { break }
                            guard data.count < 8192 else { throw NativeError("録音操作を読み取れません。") }
                            data.append(next)
                        }
                        let decoder = JSONDecoder()
                        if let captions = try? decoder.decode(CaptionChange.self, from: data) {
                            commands.yield(.captions(captions))
                        } else {
                            commands.yield(.change(try decoder.decode(InputChange.self, from: data)))
                        }
                    default: throw NativeError("録音操作を読み取れません。")
                    }
                }
                commands.yield(.stop(nil))
            } catch { commands.yield(.stop(error)) }
        }
    }
}
