import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

extension SidebarViewModel {
    func startWorkspaceObservation(dbQueue: any WriteDatabase) {
        let observation = SidebarReadStore(database: dbQueue).workspaces()
        workspaceObservation = observation.start(
            onError: { _ in },
            onChange: { [weak self] workspaces in
                Task { @MainActor in
                    guard let self, self.allWorkspaces != workspaces else { return }
                    self.allWorkspaces = workspaces
                }
            }
        )
    }

    func startProjectObservation(dbQueue: any WriteDatabase, workspaceId: UUID) {
        projectObservation?.cancel()
        projectObservationGeneration &+= 1
        let generation = projectObservationGeneration
        areSearchProjectsLoaded = false
        let observation = SidebarReadStore(database: dbQueue).projects(workspaceId: workspaceId)
        projectObservation = observation.start(
            onError: { [weak self] _ in
                Task { @MainActor in
                    guard let self,
                          self.currentWorkspace?.id == workspaceId,
                          self.projectObservationGeneration == generation else { return }
                    self.areSearchProjectsLoaded = true
                }
            },
            onChange: { [weak self] records in
                Task { @MainActor in
                    guard let self,
                          self.currentWorkspace?.id == workspaceId,
                          self.projectObservationGeneration == generation else { return }
                    let rows = FlatProjectRow.buildRows(fromRecords: records)
                    if self.flatProjects != rows {
                        self.flatProjects = rows
                    }
                    self.areSearchProjectsLoaded = true
                }
            }
        )
    }

    func startTagsObservation(dbQueue: any WriteDatabase) {
        allTagsObservation?.cancel()
        tagObservationGeneration &+= 1
        let generation = tagObservationGeneration
        areSearchTagsLoaded = false
        let observation = SidebarReadStore(database: dbQueue).tags()
        allTagsObservation = observation.start(
            onError: { [weak self] _ in
                Task { @MainActor in
                    guard let self,
                          self.tagObservationGeneration == generation else { return }
                    self.areSearchTagsLoaded = true
                }
            },
            onChange: { [weak self] tags in
                Task { @MainActor in
                    guard let self,
                          self.tagObservationGeneration == generation else { return }
                    self.allTags = tags
                    self.allAvailableTags = tags.map { TagInfo(name: $0.name, colorHex: $0.colorHex) }
                    self.areSearchTagsLoaded = true
                }
            }
        )
    }

    func startProjectOverviewObservation(dbQueue: any WriteDatabase, workspaceId: UUID) {
        allProjectsObservation?.cancel()
        let observationGeneration = projectCatalogObservationTracker.beginObservation()
        isProjectCatalogLoaded = false
        projectCatalogLoadFailed = false
        let observation = SidebarReadStore(database: dbQueue).projectOverview(workspaceId: workspaceId)
        allProjectsObservation = observation.start(
            onError: { [weak self] error in
                sidebarViewModelLogger.error("Failed to load project catalog \(AppLogger.fields(error))")
                FeatureErrorReporter.capture(error, context: ["source": "projectCatalogObservation"])
                Task { @MainActor in
                    guard let self,
                          self.currentWorkspace?.id == workspaceId,
                          self.projectCatalogObservationTracker.isCurrent(observationGeneration) else { return }
                    self.isProjectCatalogLoaded = true
                    self.projectCatalogLoadFailed = true
                }
            },
            onChange: { [weak self] projects in
                Task { @MainActor in
                    guard let self,
                          self.currentWorkspace?.id == workspaceId,
                          self.projectCatalogObservationTracker.isCurrent(observationGeneration) else { return }
                    self.mainWindowNavigation?.updateProjectAppearances(projects, workspaceId: workspaceId)
                    self.allProjectItems = projects
                    self.isProjectCatalogLoaded = true
                    self.projectCatalogLoadFailed = false
                    do {
                        try await self.mainWindowNavigation?.migrateProjectAppearances(workspaceId: workspaceId, dbQueue: dbQueue)
                    } catch {
                        sidebarViewModelLogger.error("Project appearance migration failed; retained legacy settings")
                    }
                }
            }
        )
    }

    func startInstructionsObservation(dbQueue: any WriteDatabase, workspaceId: UUID) {
        let observation = SidebarReadStore(database: dbQueue).instructions(workspaceId: workspaceId)
        instructionsObservation = observation.start(
            onError: { _ in },
            onChange: { [weak self] instructions in
                Task { @MainActor in
                    guard let self else { return }
                    self.allInstructions = instructions

                    if let selectedInstruction = self.selectedInstruction {
                        let updated = instructions.first(where: { $0.id == selectedInstruction.id })
                        if updated != selectedInstruction {
                            self.selectedInstruction = updated
                        }
                    }

                    if let selectedInstructionID = self.settings.selectedInstructionID,
                       !instructions.contains(where: { $0.id == selectedInstructionID }) {
                        self.settings.selectedInstructionID = nil
                    }
                }
            }
        )
    }

}
