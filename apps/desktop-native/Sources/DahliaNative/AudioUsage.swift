import CoreAudio
import Foundation

struct AudioUsage: Encodable {
    private(set) var input = Set<String>()
    private(set) var output = Set<String>()

    mutating func include(_ identifier: String?, input: Bool, output: Bool) {
        guard input || output else { return }
        let name = identifier.flatMap(AudioApps.audioProcessName) ?? "other"
        if input { self.input.insert(name) }
        if output { self.output.insert(name) }
    }

    static func sample() throws -> Self {
        var usage = Self()
        #if DAHLIA_AUDIO_FIXTURE
        usage.include("us.zoom.xos", input: true, output: true)
        usage.include(nil, input: false, output: true)
        #else
        for process in try AudioHardwareSystem.shared.processes {
            do {
                let input = try process.isRunningInput
                let output = try process.isRunningOutput
                if input || output { usage.include(try process.bundleID, input: input, output: output) }
            } catch let error as NSError where error.code == Int(kAudioHardwareBadObjectError) { continue }
        }
        #endif
        return usage
    }
}
