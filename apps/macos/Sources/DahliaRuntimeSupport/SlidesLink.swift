import Foundation

/// One stable link per slides artifact; it opens the slides window.
public enum SlidesLink {
    public static func url(artifactID: UUID) -> URL {
        URL(string: "dahlia://artifacts/\(TypeID.encode(artifactID, as: .artifact))")!
    }

    public static func artifactID(from url: URL) -> UUID? {
        let path = url.pathComponents.filter { $0 != "/" }
        guard url.scheme?.lowercased() == "dahlia", url.host?.lowercased() == "artifacts", path.count == 1 else { return nil }
        return (try? TypeID.decode(path[0], as: .artifact)) ?? UUID(uuidString: path[0])
    }
}

/// Posted by `dahlia-mcp` after it changes an artifact, so open windows read it again.
public enum DahliaArtifactChangeNotification {
    public static func name(artifactID: UUID) -> Notification.Name {
        Notification.Name("com.dahlia.artifact.changed." + artifactID.uuidString.lowercased())
    }

    /// The Workspace's artifact list, for the sidebar.
    public static func name(workspaceID: UUID) -> Notification.Name {
        Notification.Name("com.dahlia.artifacts.changed." + workspaceID.uuidString.lowercased())
    }

    public static func post(artifactID: UUID, workspaceID: UUID) {
        for name in [name(artifactID: artifactID), name(workspaceID: workspaceID)] {
            DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
        }
    }
}
