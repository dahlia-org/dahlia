package struct ProjectCatalogObservationTracker {
    package private(set) var generation: UInt = 0

    package mutating func beginObservation() -> UInt {
        generation &+= 1
        return generation
    }

    package mutating func invalidate() {
        generation &+= 1
    }

    package func isCurrent(_ candidate: UInt) -> Bool {
        candidate == generation
    }
}
