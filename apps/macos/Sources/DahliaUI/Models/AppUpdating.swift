import Observation

@MainActor
package protocol AppUpdating: AnyObject, Observable {
    var availableVersion: String? { get }
    var isUpdateAvailable: Bool { get }
    var canCheckForUpdates: Bool { get }
    func showUpdateDialog()
    func checkForUpdates()
    func checkForUpdateInformation()
}
