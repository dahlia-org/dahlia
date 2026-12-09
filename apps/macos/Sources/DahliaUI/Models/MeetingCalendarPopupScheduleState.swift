package struct MeetingCalendarPopupScheduleState {
    package private(set) var generation: UInt64 = 0
    package private(set) var scheduledIdentifiers = Set<String>()
    package private(set) var deliveredIdentifiers = Set<String>()

    package mutating func replace(with identifiers: Set<String>) -> UInt64 {
        generation &+= 1
        scheduledIdentifiers = identifiers
        deliveredIdentifiers.formIntersection(identifiers)
        return generation
    }

    package mutating func cancel() {
        generation &+= 1
        scheduledIdentifiers.removeAll()
        deliveredIdentifiers.removeAll()
    }

    package mutating func claim(_ identifier: String, generation expectedGeneration: UInt64) -> Bool {
        guard generation == expectedGeneration,
              scheduledIdentifiers.contains(identifier)
        else { return false }
        return deliveredIdentifiers.insert(identifier).inserted
    }

    package init() {}
}
