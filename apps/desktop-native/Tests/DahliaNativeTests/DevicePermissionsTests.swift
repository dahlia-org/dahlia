import AVFoundation
import EventKit
import Testing
@testable import DahliaNative

@Test func readingDevicePermissionsDistinguishesUndecidedRestrictedAndUnavailable() {
    #expect(DeviceAccess.microphone(.notDetermined) == .notDetermined)
    #expect(DeviceAccess.microphone(.restricted) == .restricted)
    #expect(DeviceAccess.microphone(.authorized) == .granted)
    #expect(DeviceAccess.calendar(.fullAccess) == .granted)
    #expect(DeviceAccess.calendar(.writeOnly) == .denied)
    #expect(DeviceAccess.calendar(.restricted) == .restricted)
    #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 0) == .granted)
    #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 1) == .denied)
    #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 2) == .notDetermined)
}

@Test func screenAccessCannotBeRequestedByTheHelper() async {
    await #expect(throws: NativeError.self) { try await DevicePermissions.read(request: "screen") }
    await #expect(throws: NativeError.self) { try await DevicePermissions.read(request: "systemAudio") }
}
