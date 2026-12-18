import Observation
import SwiftUI

/// Keeps ancestor popovers open while the pointer is inside a nested submenu.
@MainActor
@Observable
package final class BreadcrumbHoverSession {
    package private(set) var dismissalGeneration = 0
    private var hoveredPaths: [UUID: [UUID]] = [:]
    private var activatedPaths: [UUID: [UUID]] = [:]

    package func update(id: UUID, ancestors: [UUID], isHovered: Bool) {
        if isHovered {
            hoveredPaths[id] = ancestors + [id]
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
        activatedPaths[id] = ancestors + [id]
        return true
    }

    package func dismissAll() {
        hoveredPaths.removeAll()
        activatedPaths.removeAll()
        dismissalGeneration += 1
    }

    package func dismiss(id: UUID) {
        hoveredPaths = hoveredPaths.filter { !$0.value.contains(id) }
        activatedPaths = activatedPaths.filter { !$0.value.contains(id) }
    }

    package func isActivated(id: UUID) -> Bool {
        activatedPaths.values.contains { $0.contains(id) }
    }

    package func isActive(id: UUID) -> Bool {
        isHovered(id: id) || isActivated(id: id)
    }

    package func isHovered(id: UUID) -> Bool {
        hoveredPaths.values.contains { $0.contains(id) }
    }

    package init() {}
}

package extension EnvironmentValues {
    @Entry var breadcrumbAncestorIDs: [UUID] = []
}
