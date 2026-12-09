import DahliaFoundation
import DahliaStorage
import Foundation
@testable import DahliaDomain
#if canImport(Testing)
    @testable import Dahlia
    @testable import DahliaUI

    struct ProjectWorkspaceTestContext {
        let rootURL: URL
        let workspaceURL: URL
        let trashURL: URL
        let database: AppDatabaseManager
        let repository: MeetingRepository
        let workspace: WorkspaceRecord
        let service: ProjectWorkspaceService
    }
#endif
