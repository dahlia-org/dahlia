@testable import DahliaUI
#if canImport(Testing)
    import SwiftUI
    import Testing
    @testable import Dahlia

    struct DahliaButtonColorTests {
        /// A new dynamic `NSColor` per call never compares equal, so every button and switch reported a changed style on each
        /// body evaluation and a settings page could stop converging.
        @Test(arguments: DahliaDesign.Button.InteractionState.allCases)
        func backgroundColorsAreStableAcrossCalls(state: DahliaDesign.Button.InteractionState) {
            let primary = DahliaDesign.primaryButtonBackgroundColor(for: state)
            let secondary = DahliaDesign.secondaryButtonBackgroundColor(for: state)
            #expect(primary == DahliaDesign.primaryButtonBackgroundColor(for: state))
            #expect(secondary == DahliaDesign.secondaryButtonBackgroundColor(for: state))
        }

        @Test
        func statesKeepDistinctColors() {
            #expect(DahliaDesign.primaryButtonBackgroundColor(for: .normal) != DahliaDesign.primaryButtonBackgroundColor(for: .hovered))
            #expect(DahliaDesign.secondaryButtonBackgroundColor(for: .normal) != DahliaDesign.secondaryButtonBackgroundColor(for: .pressed))
        }
    }
#endif
