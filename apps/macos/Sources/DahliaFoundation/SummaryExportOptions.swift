package struct SummaryExportOptions: Codable, Equatable {
    package let exportsToWorkspace: Bool

    package static let manual = Self(exportsToWorkspace: true)

    package static func merging(_ options: [Self]) -> Self {
        Self(exportsToWorkspace: options.contains(where: \.exportsToWorkspace))
    }

    package init(exportsToWorkspace: Bool) {
        self.exportsToWorkspace = exportsToWorkspace
    }
}
