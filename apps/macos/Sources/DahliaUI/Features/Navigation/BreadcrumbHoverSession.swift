import Observation
import SwiftUI

/// One selected branch keeps ancestors open without presenting unrelated menus.
@MainActor
@Observable
package final class BreadcrumbHoverSession {
    package private(set) var dismissalGeneration = 0
    private var branch: [UUID] = []
    private var activatedDepth = 0
    private var hoveredPaths: [UUID: [UUID]] = [:]

    package func update(id: UUID, ancestors: [UUID], isHovered: Bool) {
        if isHovered {
            let path = ancestors + [id]
            if !branch.starts(with: path) { select(path) }
            hoveredPaths[id] = path
        } else {
            hoveredPaths.removeValue(forKey: id)
        }
    }

    package func activate(id: UUID, ancestors: [UUID], action: (() -> Void)?) -> Bool {
        if let action {
            dismissAll()
            action()
            return false
        }
        select(ancestors + [id])
        activatedDepth = branch.count
        return true
    }

    package func dismissAll() {
        branch = []
        activatedDepth = 0
        hoveredPaths.removeAll()
        dismissalGeneration += 1
    }

    package func dismiss(id: UUID) {
        guard let index = branch.firstIndex(of: id) else { return }
        select(Array(branch.prefix(index)))
    }

    package func isSelected(id: UUID) -> Bool {
        branch.contains(id)
    }

    package func isActivated(id: UUID) -> Bool {
        branch.prefix(activatedDepth).contains(id)
    }

    package func isActive(id: UUID) -> Bool {
        isSelected(id: id) && (isHovered(id: id) || isActivated(id: id))
    }

    package func isHovered(id: UUID) -> Bool {
        hoveredPaths.values.contains { $0.contains(id) }
    }

    private func select(_ path: [UUID]) {
        activatedDepth = min(activatedDepth, zip(branch, path).prefix { $0.0 == $0.1 }.count)
        branch = path
        hoveredPaths = hoveredPaths.filter { path.starts(with: $0.value) }
    }

    package init() {}
}

package extension EnvironmentValues {
    @Entry var breadcrumbAncestorIDs: [UUID] = []
}
