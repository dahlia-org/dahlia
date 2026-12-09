import CoreAudio
import DahliaFoundation

package struct MicrophoneDevice: Identifiable, Hashable {
    package let id: AudioDeviceID
    package let name: String
    package let isBuiltIn: Bool

    package init(id: AudioDeviceID, name: String, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
    }
}
