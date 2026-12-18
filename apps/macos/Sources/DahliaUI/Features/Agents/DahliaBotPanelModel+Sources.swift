import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension DahliaBotPanelModel {
    func refreshConnectors() async {
        let generation = agentGeneration
        let snapshot = await loadConnectorSettings()
        guard generation == agentGeneration, !Task.isCancelled else { return }
        loadConnectors(snapshot.settings, providers: snapshot.providers)
    }

    func loadConnectors(_ settings: AgentMCPSettings, providers: [AgentMCPProvider]) {
        servers = Self.sourceServers(in: settings, providers: providers)
        workerToolServers = AgentWorkerTools.listedServers(settings)
        services = Dictionary(settings.servers.map { ($0.name, $0.service) }) { first, _ in first }
        self.providers = Dictionary(settings.servers.map { server in
            (server.name, server.direct != nil ? L10n.mcpDirectSection : server.providerID.flatMap(settings.provider(id:))?.host ?? "")
        }) { first, _ in first }
        // Excluding a connector from new choices does not retire an existing source's connection.
        connections = Dictionary(uniqueKeysWithValues: settings.piServers.keys.compactMap { name in
            settings.connectionID(for: name).map { (name, $0) }
        })
    }

    static func sourceServers(in settings: AgentMCPSettings, providers: [AgentMCPProvider]) -> [String] {
        let excluded = Set(["system.ai.web_search", "system.ai.google_drive", "system.ai.google_calendar"])
        let registered = settings.piServers
        // Match Settings: direct servers first, then provider sections with built-in services before custom services.
        let ordered = settings.servers.filter { $0.direct != nil } + providers.flatMap { provider in
            settings.servers.filter { $0.direct == nil && $0.providerID == provider.id }.sorted { lhs, rhs in
                if lhs.service.hasPrefix("system.ai.") != rhs.service.hasPrefix("system.ai.") { return lhs.service.hasPrefix("system.ai.") }
                return lhs.service < rhs.service
            }
        }
        return ordered.filter { registered[$0.name] != nil && !excluded.contains($0.service) }.map(\.name)
    }

    /// What a server reads from: every Slack server is one choice and every mail server another, so the user picks the
    /// kind and gets its first server without choosing each time. Any other server is its own choice.
    static func group(of server: String, service: String) -> String {
        let name = "\(server) \(service)".lowercased()
        if name.contains("slack") { return "slack" }
        if ["gmail", "mail", "outlook"].contains(where: name.contains) { return "mail" }
        return server
    }

    func group(_ server: String) -> String {
        Self.group(of: server, service: services[server] ?? server)
    }

    func groupDisplayName(_ server: String) -> String {
        switch group(server) {
        case "slack": L10n.slack
        case "mail": L10n.agentAlwaysOnMail
        default: displayName(server)
        }
    }

    /// `servers` by group, in the order of each group's first server.
    var serverGroups: [[String]] {
        var groups: [[String]] = []
        var index: [String: Int] = [:]
        for server in servers {
            let key = group(server)
            if let position = index[key] { groups[position].append(server) } else {
                index[key] = groups.count
                groups.append([server])
            }
        }
        // Mail before Slack, then other servers in their order, after the calendar the editor puts first.
        return groups.filter { group($0[0]) == "mail" } + groups.filter { group($0[0]) == "slack" }
            + groups.filter { !["mail", "slack"].contains(group($0[0])) }
    }

    func setEnabled(_ enabled: Bool) async {
        await perform { inbox in try inbox.setPaused(!enabled) }
    }

    func edit(_ source: AgentSourceRecord?) {
        error = nil
        guard let source else {
            draft = Draft()
            chooseCalendar()
            return
        }
        let senders = (try? JSONDecoder().decode([String].self, from: Data(source.allowedSenders.utf8))) ?? []
        var edited = Draft(
            id: source.id, name: source.name, server: source.server, instructions: source.instructions,
            intervalMinutes: source.intervalMinutes, allowedSenders: senders.joined(separator: ", "), kind: source.kind,
            service: source.service
        )
        let options = source.sourceOptions
        edited.dailyEnabled = source.dailyAt != nil
        edited.leadEnabled = source.leadHours != nil
        edited.leadHours = source.leadHours ?? 24
        if let time = Self.time(source.dailyAt) { edited.dailyTime = time }
        edited.addressedOnly = options.addressedOnly == true
        edited.allowedDomains = (options.allowedDomains ?? []).joined(separator: ", ")
        edited.slackScope = options.slackScope ?? .mentions
        edited.includeChannels = (options.includeChannels ?? []).joined(separator: ", ")
        edited.excludeChannels = (options.excludeChannels ?? []).joined(separator: ", ")
        edited.weeklyEnabled = options.weeklyAt != nil
        edited.weekday = options.weekday ?? 2
        if let time = Self.time(options.weeklyAt) { edited.weeklyTime = time }
        edited.acceptedOnly = options.acceptedOnly == true
        edited.meetingStarted = options.meetingStarted == true
        edited.meetingEnded = options.meetingEnded == true
        draft = edited
    }

    func defaultName(_ draft: Draft) -> String {
        switch draft.kind {
        case "calendar": AgentSourcePreset.calendarName
        case "meeting": AgentSourcePreset.meetingName
        default: displayName(draft.server)
        }
    }

    func chooseCalendar() { choose(kind: "calendar") }
    func chooseMeetings() { choose(kind: "meeting") }
    func choose(server: String) { choose(kind: "mcp", server: server) }

    /// Follow the selected source until the user gives it a custom name.
    private func choose(kind: String, server: String = "") {
        guard var changed = draft, changed.id == nil else { return }
        let useDefaultName = changed.name.isEmpty || changed.name == defaultName(changed)
        changed.kind = kind
        changed.server = server
        changed.service = kind == "mcp" && ["mail", "slack"].contains(group(server)) ? group(server) : ""
        if useDefaultName { changed.name = defaultName(changed) }
        draft = changed
    }

    /// A server as the connector choice shows it: its name, then its provider.
    func choiceName(_ server: String) -> String {
        providers[server].flatMap(\.nilIfBlank).map { "\(server) (\($0))" } ?? server
    }

    func sourceChoiceName(_ sourceID: String) -> String {
        guard let source = sources.first(where: { $0.id == sourceID }) else { return L10n.agentAlwaysOnConnectionUnavailable }
        guard !source.connectionID.isEmpty, connections[source.server] == source.connectionID else {
            return "\(source.server) (\(L10n.agentAlwaysOnConnectionUnavailable))"
        }
        return choiceName(source.server)
    }

    func displayName(_ server: String) -> String {
        server.isEmpty ? "" : AgentMCPServer.displayName(for: services[server] ?? server)
    }

    /// The Source the draft saves. The preview shows this Source's prompt, so it is what intake will send.
    func draftSource(_ draft: Draft, now: Date = .now) -> AgentSourceRecord {
        let isMCP = draft.kind == "mcp"
        let existing = sources.first { $0.id == draft.id }
        let senders = !isMCP || draft.service == "slack" ? [] : draft.allowedSenders.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var source = AgentSourceRecord(
            id: existing?.id ?? draft.id ?? "", agentID: agentID ?? "",
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank ?? defaultName(draft),
            server: draft.server,
            instructions: isMCP ? draft.instructions.trimmingCharacters(in: .whitespacesAndNewlines) : existing?.instructions ?? "",
            intervalMinutes: draft.intervalMinutes, allowedSenders: String(
                decoding: (try? JSONEncoder().encode(senders)) ?? Data("[]".utf8),
                as: UTF8.self
            ),
            cursor: existing?.cursor, enabled: existing?.enabled ?? true,
            lastIntakeAt: existing?.lastIntakeAt,
            createdAt: existing?.createdAt ?? now, updatedAt: now
        )
        source.connectionID = isMCP ? existing?.connectionID ?? connections[draft.server] ?? "" : ""
        source.kind = draft.kind
        source.service = existing?.service ?? draft.service
        var options = AgentSourceOptions()
        switch source.service {
        case "mail":
            options.addressedOnly = draft.addressedOnly
            options.allowedDomains = Self.domains(draft.allowedDomains)
        case "slack":
            options.slackScope = draft.slackScope
            options.includeChannels = Self.channels(draft.includeChannels)
            options.excludeChannels = Self.channels(draft.excludeChannels)
        default: break
        }
        if draft.kind == "meeting" {
            options.meetingStarted = draft.meetingStarted
            options.meetingEnded = draft.meetingEnded
            options.waitForTranscript = existing?.sourceOptions.waitForTranscript
        } else if draft.kind == "calendar" {
            source.dailyAt = draft.dailyEnabled ? Self.clock(draft.dailyTime) : nil
            source.leadHours = draft.leadEnabled ? draft.leadHours : nil
            if draft.weeklyEnabled {
                options.weeklyAt = Self.clock(draft.weeklyTime)
                options.weekday = draft.weekday
            }
            options.acceptedOnly = draft.acceptedOnly
        }
        source.sourceOptions = options
        return source
    }

    /// The draft's intake prompt, as intake will send it.
    var draftPrompt: String {
        guard let draft else { return "" }
        return AgentSourcePrompt.intake(draftSource(draft), since: L10n.agentSourcePromptSince)
    }

    /// A Source's settings in a line, for its card.
    static func summary(_ source: AgentSourceRecord) -> String {
        let options = source.sourceOptions
        let choice: String? = switch source.service {
        case "mail": options.addressedOnly == true ? L10n.agentMailAddressedOnly : nil
        case "slack": options.slackScope.map(scopeName)
        default: nil
        }
        if source.kind == "calendar" { return L10n.agentCalendarScheduleHelp }
        if source.kind == "meeting" { return meetingSummary(start: options.meetingStarted == true, end: options.meetingEnded == true) }
        return [choice, source.instructions.nilIfBlank].compactMap(\.self).joined(separator: " · ")
    }

    nonisolated static func meetingSummary(start: Bool, end: Bool) -> String {
        [start ? L10n.agentMeetingStart : nil, end ? L10n.agentMeetingEnd : nil].compactMap(\.self).joined(separator: " · ")
    }

    static func scopeName(_ scope: AgentSourceOptions.SlackScope) -> String {
        switch scope {
        case .mentions: L10n.agentSlackScopeMentions
        case .joined: L10n.agentSlackScopeJoined
        case .all: L10n.agentSlackScopeAll
        }
    }

    /// Channel names as the user typed them, without `#`, spaces, or empty entries.
    nonisolated static func channels(_ text: String) -> [String] {
        text.split(separator: ",").map {
            String($0.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }

    nonisolated static func domains(_ text: String) -> [String] {
        text.split(separator: ",").map {
            String($0.trimmingCharacters(in: .whitespaces).drop { $0 == "@" }).trimmingCharacters(in: .whitespaces).lowercased()
        }.filter { !$0.isEmpty }
    }

    internal static func clock(_ date: Date) -> String {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", time.hour ?? 8, time.minute ?? 0)
    }

    private static func time(_ clock: String?) -> Date? {
        guard let clock, let components = AgentInboxService.dailyComponents(clock) else { return nil }
        return Calendar.current.date(bySettingHour: components.hour, minute: components.minute, second: 0, of: .now)
    }

    func saveDraft() async {
        guard let draft, agentID != nil else { return }
        let generation = agentGeneration
        var source = draftSource(draft)
        // Another MCP server has no settings of its own, so what to read is the whole request.
        guard !source.name.isEmpty, source.kind != "mcp" || (!source.server.isEmpty && !source.connectionID.isEmpty
            && (!source.service.isEmpty || !source.instructions.isEmpty)) else {
            error = L10n.agentAlwaysOnRequired
            return
        }
        if source.id.isEmpty { source.id = UUID.v7().uuidString }
        let saved = source
        await perform { inbox in try inbox.saveSource(saved) }
        guard generation == agentGeneration else { return }
        if error == nil { self.draft = nil }
    }

    func setEnabled(_ source: AgentSourceRecord, enabled: Bool) async {
        var changed = source
        changed.enabled = enabled
        changed.updatedAt = .now
        let saved = changed
        await perform { inbox in try inbox.saveSource(saved) }
    }

    func setInterval(_ source: AgentSourceRecord, minutes: Int) async {
        guard minutes != source.intervalMinutes else { return }
        var changed = source
        changed.intervalMinutes = minutes
        changed.updatedAt = .now
        let saved = changed
        await perform { inbox in try inbox.saveSource(saved) }
    }

    /// Opens the thread the Source's intake runs show in, making it when no intake has run yet.
    func openIntakeThread(_ source: AgentSourceRecord) async {
        do {
            let id = try await service.orchestrator.intakeThread(sourceID: source.id)
            onOpenThread(id)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func setEnabled(_ timer: AgentTimerRecord, enabled: Bool) async {
        await perform { inbox in try inbox.setTimerEnabled(id: timer.id, enabled: enabled) }
    }

    func run(_ timer: AgentTimerRecord) async {
        await perform { inbox in try inbox.runTimer(id: timer.id) }
        if error == nil { await service.scheduleRuns(accountID: AppAccount.key) }
    }

    func savePrompt(_ timer: AgentTimerRecord, prompt: String) async {
        guard agentID == timer.agentID else { return }
        let generation = agentGeneration
        await perform { inbox in try inbox.updateTimer(id: timer.id, name: nil, schedule: nil, note: prompt, expectedNote: timer.note) }
        if generation == agentGeneration, editingTimer?.id == timer.id, error == nil { editingTimer = nil }
    }

    func delete(_ timer: AgentTimerRecord) async {
        await perform { inbox in try inbox.removeTimer(id: timer.id) }
    }

    func deleteDraft() async {
        guard let id = draft?.id else { return }
        let generation = agentGeneration
        await perform { inbox in try inbox.deleteSource(id: id) }
        guard generation == agentGeneration else { return }
        if error == nil { draft = nil }
    }

    internal func perform(_ change: @escaping @Sendable (AgentInboxService) throws -> Void) async {
        guard let agentID else { return }
        let generation = agentGeneration
        isBusy = true
        defer { if generation == agentGeneration { isBusy = false } }
        do {
            try await service.orchestrator.updateAlwaysOnSettings(agentID, change: change)
            guard generation == agentGeneration else { return }
            error = nil
        } catch {
            guard generation == agentGeneration else { return }
            self.error = error.localizedDescription
        }
        await refresh()
    }
}
