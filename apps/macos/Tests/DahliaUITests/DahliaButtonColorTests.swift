@testable import DahliaUI
#if canImport(Testing)
    import SwiftUI
    import Testing

    struct DahliaButtonColorTests {
        /// A new dynamic `NSColor` per call never compares equal, so every button and switch reported a changed style on each
        /// body evaluation and a settings page could stop converging.
        @Test(arguments: AppColorTheme.allCases, DahliaDesign.Button.InteractionState.allCases)
        func backgroundColorsAreStableAcrossCalls(theme: AppColorTheme, state: DahliaDesign.Button.InteractionState) {
            let primary = DahliaDesign.primaryButtonBackgroundColor(for: state, theme: theme)
            let secondary = DahliaDesign.secondaryButtonBackgroundColor(for: state)
            let foreground = DahliaDesign.primaryButtonForegroundColor(theme)
            let background = DahliaDesign.windowBackgroundColor(for: theme)
            let accent = DahliaDesign.accentColor(for: theme)
            #expect(primary == DahliaDesign.primaryButtonBackgroundColor(for: state, theme: theme))
            #expect(secondary == DahliaDesign.secondaryButtonBackgroundColor(for: state))
            #expect(foreground == DahliaDesign.primaryButtonForegroundColor(theme))
            #expect(background == DahliaDesign.windowBackgroundColor(for: theme))
            #expect(accent == DahliaDesign.accentColor(for: theme))
        }

        @Test
        func statesKeepDistinctColors() {
            #expect(
                DahliaDesign.primaryButtonBackgroundColor(for: .normal, theme: .dahlia)
                    != DahliaDesign.primaryButtonBackgroundColor(for: .hovered, theme: .dahlia)
            )
            #expect(DahliaDesign.secondaryButtonBackgroundColor(for: .normal) != DahliaDesign.secondaryButtonBackgroundColor(for: .pressed))
        }

        @Test
        func dahliaKeepsTheSystemAccentAndWindowColor() {
            #expect(DahliaDesign.accentColor(for: .dahlia) == nil)
            #expect(DahliaDesign.windowBackgroundColor(for: .dahlia) == Color(nsColor: .windowBackgroundColor))
            for theme in AppColorTheme.allCases where theme != .dahlia {
                #expect(DahliaDesign.accentColor(for: theme) != nil, "\(theme)")
            }
        }
    }
#endif
