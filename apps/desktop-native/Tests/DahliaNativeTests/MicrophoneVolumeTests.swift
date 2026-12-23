import Testing
@testable import DahliaNative

@Test
func inputVolumeFollowsTheSelectedBuiltInDeviceOnly() {
    let volume = InputVolume(value: 0.6, adjustable: true)
    func device(id: String = "local", isDefault: Bool = true, state: InputVolume? = volume) -> Microphone {
        Microphone(id: id, name: "Microphone", isDefault: isDefault, builtInVolume: state)
    }
    let change = InputVolumeChange(id: "local", useDefault: true, expected: 0.6, value: 0.7)
    #expect(change.matches(device()))
    #expect(!change.matches(device(id: "other")))
    #expect(!change.matches(device(isDefault: false)))
    #expect(!change.matches(device(state: nil)))
    #expect(!change.matches(device(state: InputVolume(value: nil, adjustable: false))))
    #expect(!change.matches(device(state: InputVolume(value: 0.6, adjustable: false))))
    #expect(!change.matches(device(state: InputVolume(value: 0.61, adjustable: true))))
    for value: Float in [-0.01, 0, 1, 1.1, .infinity, .nan] {
        let explicit = InputVolumeChange(id: "local", useDefault: false, expected: 0.6, value: value)
        #expect(explicit.matches(device(isDefault: false)) == (value == 0 || value == 1))
    }
}
