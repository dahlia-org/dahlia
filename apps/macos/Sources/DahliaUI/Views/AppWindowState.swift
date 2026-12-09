import Observation

@MainActor
@Observable
package final class AppWindowState {
    package var showWorkspacePicker = true

    package init() {}
}
