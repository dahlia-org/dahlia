import AppKit

@MainActor
package struct WorkspaceLoginURLOpener: LoginURLOpening {
    package func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}
