import DahliaFoundation
#if canImport(Testing)
    import AppKit
    import DahliaDomain
    import Foundation
    import SwiftUI
    import Testing
    @testable import DahliaUI

    @MainActor
    struct PreferencePresentationTests {
        @Test
        func appearanceTracksTheInjectedPreferencesWithoutChangingAnotherGraph() async throws {
            let suite = "PreferencePresentation.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let otherDefaults = try #require(UserDefaults(suiteName: suite + ".other"))
            defer {
                defaults.removePersistentDomain(forName: suite)
                otherDefaults.removePersistentDomain(forName: suite + ".other")
            }
            let preferences = PreferencesStore(defaults: defaults)
            let otherPreferences = PreferencesStore(defaults: otherDefaults)
            preferences.set(17, for: UIPreferenceKeys.interfaceTextSize)
            otherPreferences.set(14, for: UIPreferenceKeys.interfaceTextSize)
            let label = "Dahlia preference binding"
            let host = NSHostingView(rootView: Text(label).dahliaAppearance().environment(preferences))
            let other = NSHostingView(rootView: Text(label).dahliaAppearance().environment(otherPreferences))
            let originalOtherSize = other.fittingSize

            func expectedSize(_ points: CGFloat) -> CGSize {
                NSHostingView(rootView: Text(label).font(.system(size: points))).fittingSize
            }

            func renders(_ expected: CGSize) async throws -> Bool {
                let deadline = ContinuousClock.now + .seconds(2)
                while host.fittingSize != expected, ContinuousClock.now < deadline {
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(5))
                }
                return host.fittingSize == expected
            }

            #expect(host.fittingSize == expectedSize(17))
            preferences.set(18, for: UIPreferenceKeys.interfaceTextSize)
            #expect(try await renders(expectedSize(18)))
            preferences.set(40, for: UIPreferenceKeys.interfaceTextSize)
            #expect(try await renders(expectedSize(14)))
            #expect(other.fittingSize == originalOtherSize)
            #expect(other.fittingSize == expectedSize(14))
        }
    }
#endif
