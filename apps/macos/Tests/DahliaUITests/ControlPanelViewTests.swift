import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import Observation
    import SwiftUI
    import Testing

    @MainActor
    struct ControlPanelViewTests {
        @Test(arguments: [DetailTab.notes, .canvas])
        func preservesSelectedTabWhenDetailViewIsRecreatedForAnotherMeeting(selectedTab: DetailTab) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let sidebarViewModel = SidebarViewModel(settings: AppSettings())
            let navigation = MainWindowNavigation(openMainWindow: {}, openMainWindowWithoutActivation: {})
            let recordingCoordinator = MeetingLaunchCoordinator(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                mainWindowNavigation: navigation,
                onRecordingDidStart: {},
                onRecordingDidStop: {}
            )
            let state = ControlPanelViewFixtureState()
            viewModel.details.beginDraftMeeting(
                dbQueue: database.dataStore,
                workspaceURL: FileManager.default.temporaryDirectory
            )
            let hostingView = NSHostingView(rootView: ControlPanelViewFixture(
                state: state,
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                recordingCoordinator: recordingCoordinator
            ).environment(navigation)
                .environment(viewModel.settings).environment(viewModel.settings.preferences)
                .environment(ChatCoordinator(service: TestChatService(mode: .complete))))
            hostingView.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
            // A window-less hosting view has no display cycle, so each poll lays it out itself.
            #expect(await pollUntil { hostingView.layoutSubtreeIfNeeded()
                return state.detailAppearanceCount == 1
            })

            state.showsControlPanel = false
            #expect(await pollUntil { hostingView.layoutSubtreeIfNeeded()
                return state.didShowLoadingPlaceholder
            })

            viewModel.details.clearCurrentMeeting()
            viewModel.details.beginDraftMeeting(
                dbQueue: database.dataStore,
                workspaceURL: FileManager.default.temporaryDirectory
            )
            state.selectedTab = selectedTab
            state.showsControlPanel = true

            #expect(await pollUntil { hostingView.layoutSubtreeIfNeeded()
                return state.detailAppearanceCount == 2
            })
            #expect(state.selectedTab == selectedTab)
        }
    }

    @MainActor
    @Observable
    private final class ControlPanelViewFixtureState {
        var selectedTab: DetailTab = .notes
        var expandedScreenshot: ExpandedScreenshotPresentation?
        var showsControlPanel = true
        var didShowLoadingPlaceholder = false
        var detailAppearanceCount = 0
    }

    private struct ControlPanelViewFixture: View {
        @Bindable var state: ControlPanelViewFixtureState
        @Bindable var viewModel: RecordingStore
        let sidebarViewModel: SidebarViewModel
        let recordingCoordinator: MeetingLaunchCoordinator

        var body: some View {
            if state.showsControlPanel {
                ControlPanelView(
                    viewModel: viewModel,
                    sidebarViewModel: sidebarViewModel,
                    recordingCoordinator: recordingCoordinator,
                    onPresentSummaryGeneration: {},
                    selectedTab: $state.selectedTab,
                    expandedScreenshot: $state.expandedScreenshot
                )
                .onAppear {
                    state.detailAppearanceCount += 1
                }
            } else {
                ProgressView()
                    .onAppear {
                        state.didShowLoadingPlaceholder = true
                    }
            }
        }
    }
#endif
