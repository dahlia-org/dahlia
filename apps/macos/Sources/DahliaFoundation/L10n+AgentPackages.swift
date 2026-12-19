import Foundation

package extension L10n {
    static var agentPackageScheduleDaily: String { String(localized: "agents.package.schedule.daily", bundle: bundle) }
    static var agentPackageScheduleWeekdays: String { String(localized: "agents.package.schedule.weekdays", bundle: bundle) }
    static func agentPackageScheduleEvery(_ value: String) -> String {
        String(format: String(localized: "agents.package.schedule.every", bundle: bundle), value)
    }

    static func agentPackageScheduleWeekly(_ days: String) -> String {
        String(format: String(localized: "agents.package.schedule.weekly", bundle: bundle), days)
    }

    static func agentPackageScheduleAt(_ days: String, _ time: String) -> String {
        String(format: String(localized: "agents.package.schedule.at", bundle: bundle), days, time)
    }

    static var agentPackageSourceInactive: String { String(localized: "agents.package.sourceInactive", bundle: bundle) }
    static var agentPackageConnectorDetails: String { String(localized: "agents.package.connectorDetails", bundle: bundle) }
    static var agentPackageConnectionSelection: String { String(localized: "agents.package.connectionSelection", bundle: bundle) }
    static var agentPackageBinary: String { String(localized: "agents.package.binary", bundle: bundle) }
    static var agentPackageImport: String { String(localized: "agents.package.import", bundle: bundle) }
    static var agentPackageExport: String { String(localized: "agents.package.export", bundle: bundle) }
    static var agentPackageInvalid: String { String(localized: "agents.package.invalid", bundle: bundle) }
    static var agentPackageConnections: String { String(localized: "agents.package.connections", bundle: bundle) }
    static var agentPackageRequired: String { String(localized: "agents.package.required", bundle: bundle) }
    static var agentPackageOptional: String { String(localized: "agents.package.optional", bundle: bundle) }
    static var agentPackageUnbound: String { String(localized: "agents.package.unbound", bundle: bundle) }
    static var agentPackageBuiltin: String { String(localized: "agents.package.builtin", bundle: bundle) }
    static var agentPackageConnectionHint: String { String(localized: "agents.package.connectionHint", bundle: bundle) }
    static var agentPackageWebHint: String { String(localized: "agents.package.webHint", bundle: bundle) }
    static var agentPackageContents: String { String(localized: "agents.package.contents", bundle: bundle) }
    static var agentPackageImportHint: String { String(localized: "agents.package.importHint", bundle: bundle) }
    static var agentPackageExportHint: String { String(localized: "agents.package.exportHint", bundle: bundle) }
}
