#if canImport(Testing)
    @testable import DahliaFoundation
    import Foundation
    import Testing

    struct PiAgentDirectoryLocatorTests {
        @Test func workRootsFollowTheDevelopmentProfileWithoutChangingProduction() {
            let first = URL(filePath: "/tmp/project-a/worktree/.dahlia")
            let second = URL(filePath: "/tmp/project-b/worktree/.dahlia")
            let firstPath = PiAgentDirectoryLocator.workingDirectoryPath(profile: .development, developmentDirectory: first)
            let secondPath = PiAgentDirectoryLocator.workingDirectoryPath(profile: .development, developmentDirectory: second)
            #expect(firstPath.hasPrefix("~/Dahlia-Development/worktrees/"))
            #expect(firstPath != secondPath)
            #expect(firstPath == PiAgentDirectoryLocator.workingDirectoryPath(
                profile: .development, developmentDirectory: first.appending(path: "child/..")
            ))
            #expect(PiAgentDirectoryLocator.workingDirectoryPath(profile: .production, developmentDirectory: first) == "~/Dahlia")
            #expect(PiAgentDirectoryLocator.workingDirectoryPath(profile: .development, developmentDirectory: nil) == "~/Dahlia-Development")
        }
    }
#endif
