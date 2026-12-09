#if canImport(Testing)
    import DahliaFoundation
    import Testing

    struct RevisionSignalTests {
        @Test func revisionsReplayAndCoalesceOnlyWithinTheirOwner() async {
            let first = RevisionSignal()
            let second = RevisionSignal()
            var updates = first.updates().makeAsyncIterator()
            #expect(await updates.next() == 0)
            first.advance()
            first.advance()
            #expect(await updates.next() == 2)
            #expect(second.current == 0)
        }

        @Test func releasingTheOwnerFinishesItsStream() async throws {
            var owner: RevisionSignal? = RevisionSignal()
            var updates = try #require(owner?.updates().makeAsyncIterator())
            #expect(await updates.next() == 0)
            owner = nil
            #expect(await updates.next() == nil)
        }
    }
#endif
