/// Value-only launch progress shared by database preparation and its UI projection.
package enum AppStartupPhase: Equatable, Sendable {
    case preparing, restoring, updating, loadingWorkspaces
}
