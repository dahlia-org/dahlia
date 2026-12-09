package enum SummaryExportType: String, Codable {
    case workspace = "vault"
    case googleDocs = "google_docs"
    /// Retain decoding of existing export history after Server Artifact retirement.
    case dahliaArtifact = "dahlia_artifact"
}
