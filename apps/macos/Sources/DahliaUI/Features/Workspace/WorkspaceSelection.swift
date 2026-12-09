import DahliaFoundation
import Observation

@MainActor
@Observable
package final class WorkspaceSelection {
    package var workspace: WorkspaceRecord?

    package init() {}
}
