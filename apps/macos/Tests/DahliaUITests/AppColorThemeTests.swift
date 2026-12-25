import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing

    @MainActor
    struct AppColorThemeTests {
        /// Columns: `.tint`, `Color.accentColor`, the window background, and the primary button fill.
        @Test func savedThemeRecolorsAnOpenViewInPlaceAndLeavesTheAppearanceAlone() async throws {
            let suite = "AppColorThemeTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(generalDefaults: defaults)
            let host = NSHostingView(rootView: Swatches()
                .dahliaAppearance()
                .environment(settings.preferences)
                .environment(\.colorScheme, .light))
            host.frame = CGRect(x: 0, y: 0, width: 40, height: 10)
            host.appearance = NSAppearance(named: .aqua)
            let dahlia = try colors(host)

            settings.appColorTheme = .grove

            #expect(defaults.string(forKey: AppColorTheme.userDefaultsKey) == AppColorTheme.grove.rawValue)
            #expect(settings.appAppearance == .system)
            let grove = NSColor(rgb: AppColorTheme.grove.light.accent)
            #expect(await pollUntil { matches(host, [0: grove, 1: grove, 3: grove]) })
            let tinted = try colors(host)
            #expect(!isClose(tinted[2], dahlia[2]))
            #expect(!isClose(tinted[2], grove))

            settings.appColorTheme = .dahlia

            #expect(await pollUntil { matches(host, Dictionary(uniqueKeysWithValues: dahlia.enumerated().map { ($0, $1) })) })
        }

        @Test(arguments: [CGFloat(410), CGFloat(260)])
        func permissionGuideTracksThemeChangesWithoutReopening(width: CGFloat) async throws {
            _ = NSApplication.shared
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(generalDefaults: defaults)
            let panel = PermissionGuidePanel.makePanel(.microphone, width: width, preferences: settings.preferences) {}
            let host = try #require(panel.contentView)
            let original = try colors(host)[2]
            settings.appColorTheme = .grove
            #expect(await pollUntil {
                guard let background = try? colors(host)[2] else { return false }
                return !isClose(background, original)
            })
            settings.appColorTheme = .dahlia
            #expect(await pollUntil { matches(host, [2: original]) })
        }

        @Test func unknownStoredThemeFallsBackToDahlia() throws {
            let suite = "AppColorThemeTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("retired", forKey: AppColorTheme.userDefaultsKey)
            #expect(AppSettings(generalDefaults: defaults).appColorTheme == .dahlia)
        }

        private struct Swatches: View {
            @Environment(\.dahliaColorTheme) private var theme

            var body: some View {
                HStack(spacing: 0) {
                    Rectangle().fill(.tint)
                    Rectangle().fill(Color.accentColor)
                    Rectangle().fill(.dahliaWindowBackground)
                    Rectangle().fill(DahliaDesign.primaryButtonBackgroundColor(for: .normal, theme: theme))
                }
                .frame(width: 40, height: 10)
            }
        }

        private func matches(_ host: NSView, _ expected: [Int: NSColor]) -> Bool {
            guard let colors = try? colors(host) else { return false }
            return expected.allSatisfy { isClose(colors[$0.key], $0.value) }
        }

        private func colors(_ host: NSView) throws -> [NSColor] {
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
            return try (0 ..< 4).map { column in
                let color = try #require(bitmap.colorAt(x: Int((CGFloat(column) * 10 + 5) * scale), y: Int(5 * scale)))
                return try #require(color.usingColorSpace(.sRGB))
            }
        }

        private func isClose(_ first: NSColor, _ second: NSColor) -> Bool {
            guard let second = second.usingColorSpace(.sRGB) else { return false }
            return abs(first.redComponent - second.redComponent) < 0.03
                && abs(first.greenComponent - second.greenComponent) < 0.03
                && abs(first.blueComponent - second.blueComponent) < 0.03
        }
    }
#endif
