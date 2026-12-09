import Foundation
import Observation

@MainActor
@Observable
package final class MainSidebarAccountMenuNavigationState {
    package enum ActiveMenu: Equatable {
        case root
        case languages
        case appearance
    }

    package var activeMenu = ActiveMenu.root
    package var rootSelection: Int?
    package var submenuSelection: Int?

    package func reset() {
        activeMenu = .root
        rootSelection = nil
        submenuSelection = nil
    }

    package func selectRoot(_ index: Int) {
        activeMenu = .root
        rootSelection = index
        submenuSelection = nil
    }

    package func showSubmenu(_ menu: ActiveMenu) {
        activeMenu = menu
        submenuSelection = nil
    }

    package func returnToRoot() {
        activeMenu = .root
        submenuSelection = nil
    }

    package func selectSubmenu(_ index: Int) {
        submenuSelection = index
    }

    package static func nextEnabledIndex(
        from currentIndex: Int?,
        direction: Int,
        count: Int,
        isEnabled: (Int) -> Bool
    ) -> Int? {
        guard count > 0 else { return nil }
        var index = currentIndex ?? (direction > 0 ? -1 : 0)
        for _ in 0 ..< count {
            index = (index + direction + count) % count
            if isEnabled(index) {
                return index
            }
        }
        return nil
    }

    package static func firstEnabledIndex(
        matching prefix: String,
        titles: [String],
        isEnabled: (Int) -> Bool
    ) -> Int? {
        titles.indices.first { index in
            isEnabled(index) && titles[index].range(
                of: prefix,
                options: [.anchored, .caseInsensitive, .diacriticInsensitive],
                locale: .current
            ) != nil
        }
    }

    package init() {}
}
