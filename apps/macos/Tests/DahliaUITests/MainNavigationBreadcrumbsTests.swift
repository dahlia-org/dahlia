import AppKit
import DahliaFoundation
import DahliaStorage
import SwiftUI
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct MainNavigationBreadcrumbsTests {
        @Test
        func hoverPopoverDoesNotConsumeParentClicksAndReleasesClosedContent() {
            let coordinator = BreadcrumbPopover<Text>.Coordinator()
            #expect(coordinator.popover.behavior == .applicationDefined)
            #expect(coordinator.popover.contentViewController == nil)
            let anchor = NSView()
            coordinator.update(isPresented: true, content: Text("Project"), anchor: anchor, arrowEdge: .trailing)
            #expect(coordinator.popover.contentViewController is NSHostingController<Text>)
            #expect(!coordinator.popover.isShown)
            coordinator.update(isPresented: false, content: Text("Project"), anchor: anchor, arrowEdge: .trailing)
            #expect(coordinator.popover.contentViewController == nil)
        }

        @Test(arguments: [false, true])
        func primaryActivationOpensSelectorOrNavigates(navigates: Bool) {
            let session = BreadcrumbHoverSession()
            let parentID = UUID()
            let id = UUID()
            var navigated = false
            let isPresented = session.activate(id: id, ancestors: [parentID], action: navigates ? {
                #expect(session.dismissalGeneration == 1)
                navigated = true
            } : nil)
            #expect(isPresented == !navigates)
            #expect(navigated == navigates)
            #expect(!session.isHovered(id: id))
            #expect(!session.isHovered(id: parentID))
            #expect(session.isActivated(id: id) == !navigates)
            #expect(session.isActive(id: parentID) == !navigates)
            #expect(session.dismissalGeneration == (navigates ? 1 : 0))
            session.dismissAll()
            #expect(!session.isActive(id: id))
            #expect(!session.isActive(id: parentID))
        }

        @Test
        func keyboardActivationAndOutsideDismissalDoNotFabricateHover() async throws {
            let session = BreadcrumbHoverSession()
            let parentID = UUID()
            let id = UUID()
            #expect(session.activate(id: id, ancestors: [parentID], action: nil))
            #expect(!session.isHovered(id: id))
            #expect(session.isActive(id: parentID))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let trigger = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
            window.contentView?.addSubview(trigger)
            let monitor = OutsideClickMonitor.Coordinator { session.dismiss(id: parentID) }
            let click = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: CGPoint(x: 150, y: 150), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
            ))
            #expect(monitor.handle(click, in: trigger) === click)
            #expect(await pollUntil { !session.isActive(id: parentID) })
            #expect(!session.isActive(id: id))
            #expect(!session.isSelected(id: id))
        }

        @Test(arguments: [false, true])
        func siblingHandoffSelectsOneBranchAndIgnoresOldCallbacks(explicit: Bool) {
            let session = BreadcrumbHoverSession()
            let firstID = UUID()
            let secondID = UUID()
            #expect(session.activate(id: firstID, ancestors: [], action: nil))
            if explicit {
                #expect(session.activate(id: secondID, ancestors: [], action: nil))
            } else {
                session.update(id: secondID, ancestors: [], isHovered: true)
            }
            #expect(!session.isSelected(id: firstID))
            #expect(!session.isActive(id: firstID))
            #expect(!session.isActivated(id: firstID))
            #expect(session.isActive(id: secondID))
            session.update(id: firstID, ancestors: [], isHovered: false)
            session.dismiss(id: firstID)
            #expect(session.isActive(id: secondID))
            session.update(id: secondID, ancestors: [], isHovered: false)
            #expect(session.isActive(id: secondID) == explicit)
        }

        @Test
        func nestedHandoffRetainsActivatedAncestorsWithoutResurrectingSiblings() {
            let session = BreadcrumbHoverSession()
            let parentID = UUID()
            let firstID = UUID()
            let secondID = UUID()
            #expect(session.activate(id: parentID, ancestors: [], action: nil))
            session.update(id: firstID, ancestors: [parentID], isHovered: true)
            #expect(session.isActivated(id: parentID))
            #expect(session.isActive(id: firstID))
            #expect(session.activate(id: firstID, ancestors: [parentID], action: nil))
            session.update(id: secondID, ancestors: [parentID], isHovered: true)
            #expect(session.isActivated(id: parentID))
            #expect(!session.isActive(id: firstID))
            #expect(session.isActive(id: secondID))
            session.update(id: parentID, ancestors: [], isHovered: true)
            #expect(session.isSelected(id: secondID))
            session.dismiss(id: firstID)
            #expect(session.isActive(id: secondID))
            session.update(id: secondID, ancestors: [parentID], isHovered: false)
            #expect(!session.isActive(id: secondID))
            #expect(session.isActive(id: parentID))
            session.dismiss(id: secondID)
            #expect(session.isActivated(id: parentID))
            session.dismissAll()
            #expect(!session.isActive(id: parentID))
            #expect(!session.isActive(id: secondID))
        }

        @Test
        func projectPathUsesParentsAndStopsAtMissingOrCyclicLinks() {
            let root = project(name: "Root")
            let child = project(name: "Child", parentID: root.id)
            var projects = [root.id: root, child.id: child]
            #expect(MainNavigationBreadcrumbs.projectPath(projectID: child.id, projects: projects).map(\.id) == [root.id, child.id])
            #expect(MainNavigationBreadcrumbs.projectPath(projectID: nil, projects: projects).isEmpty)
            #expect(MainNavigationBreadcrumbs.projectPath(projectID: UUID(), projects: projects).isEmpty)

            projects.removeValue(forKey: root.id)
            #expect(MainNavigationBreadcrumbs.projectPath(projectID: child.id, projects: projects).map(\.id) == [child.id])
            var cyclicRoot = root
            cyclicRoot.parentProjectId = child.id
            projects[root.id] = cyclicRoot
            #expect(MainNavigationBreadcrumbs.projectPath(projectID: child.id, projects: projects).map(\.id) == [root.id, child.id])
        }

        @Test(arguments: [500.0, 1000.0], [false, true])
        func longBreadcrumbsKeepHeaderSize(width: Double, reservesChatControl: Bool) throws {
            let root = project(name: "01_PCA")
            let child = project(name: "IPF", parentID: root.id)
            let projects = [root.id: root, child.id: child]
            let workspace = WorkspaceRecord(id: UUID(), name: "Test", createdAt: .now, lastOpenedAt: .now)
            do {
                let header = MainDetailHeader(
                    reservesChatControl: reservesChatControl,
                    leadingInset: 0
                ) {
                    MainNavigationBreadcrumbs(
                        workspace: workspace,
                        workspaces: [workspace],
                        projects: projects,
                        projectID: child.id,
                        meetingTitle: String(repeating: "全体プロジェクト会議・設計のリカバリープラン", count: 10),
                        meetings: nil,
                        onOpenMeeting: { _ in },
                        appearanceForProject: { _ in .workspaceDefault },
                        onSelectWorkspace: { _ in },
                        onShowProjects: {},
                        onOpenProject: { _ in }
                    )
                }
                .frame(width: width)
                let image = try #require(ImageRenderer(content: header).nsImage)
                #expect(image.size == CGSize(width: width, height: DahliaDesign.windowHeaderHeight))
            }
        }

        @Test
        func nestedHoverKeepsAncestorsOpenAndClearsOnExit() {
            let session = BreadcrumbHoverSession()
            let parentID = UUID()
            let childID = UUID()
            let siblingID = UUID()
            session.update(id: parentID, ancestors: [], isHovered: true)
            #expect(session.isHovered(id: parentID))
            session.update(id: childID, ancestors: [parentID], isHovered: true)
            session.update(id: parentID, ancestors: [], isHovered: false)
            #expect(session.isHovered(id: parentID))
            #expect(session.isHovered(id: childID))
            #expect(!session.isHovered(id: siblingID))
            session.update(id: childID, ancestors: [parentID], isHovered: false)
            #expect(!session.isHovered(id: parentID))
            #expect(!session.isHovered(id: childID))
        }

        @Test
        func navigationDismissesAllHoverBranches() {
            let session = BreadcrumbHoverSession()
            let parentID = UUID()
            let childID = UUID()
            session.update(id: childID, ancestors: [parentID], isHovered: true)
            session.dismissAll()
            #expect(!session.isHovered(id: parentID))
            #expect(!session.isHovered(id: childID))
            #expect(session.dismissalGeneration == 1)
        }

        private func project(name: String, parentID: UUID? = nil) -> ProjectOverviewItem {
            ProjectOverviewItem(
                projectId: UUID(),
                projectName: name,
                projectDisplayName: name,
                parentProjectId: parentID,
                createdAt: .now,
                meetingCount: 0
            )
        }
    }
#endif
