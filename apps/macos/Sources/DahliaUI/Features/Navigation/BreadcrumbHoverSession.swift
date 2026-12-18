import Observation
import SwiftUI

/// Keeps ancestor popovers open while the pointer is inside a nested submenu.
@MainActor
@Observable
package final class BreadcrumbHoverSession {
    package private(set) var dismissalGeneration = 0
    private var hoveredPaths: [UUID: [UUID]] = [:]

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
        update(id: id, ancestors: ancestors, isHovered: true)
        return true
    }

    package func dismissAll() {
        hoveredPaths.removeAll()
        dismissalGeneration += 1
    }

    package func isHovered(id: UUID) -> Bool {
        hoveredPaths.values.contains { $0.contains(id) }
    }

    package init() {}
}

package extension EnvironmentValues {
    @Entry var breadcrumbAncestorIDs: [UUID] = []
}
