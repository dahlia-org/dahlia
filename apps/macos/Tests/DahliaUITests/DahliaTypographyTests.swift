import AppKit
import DahliaFoundation
import Foundation
import SwiftUI
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct DahliaTypographyTests {
        @Test
        @MainActor
        func interfaceStylesResolveTo14And12PointsInSwiftUIAndAppKit() {
            let context = EnvironmentValues().fontResolutionContext
            #expect(Font.dahliaBody.resolve(in: context).pointSize == 14)
            #expect(Font.dahliaHeadline.resolve(in: context).pointSize == 14)
            #expect(Font.dahliaSectionHeader.resolve(in: context).pointSize == 12)
            #expect(Font.dahliaSecondary.resolve(in: context).pointSize == 12)
            #expect(Font.dahliaTitle3.resolve(in: context).pointSize == 15)
            #expect(Font.dahliaTitle2.resolve(in: context).pointSize == 17)
            #expect(Font.dahliaTitle.resolve(in: context).pointSize == 22)
            #expect(Font.dahliaLargeTitle.resolve(in: context).pointSize == 26)
            #expect(NSFont.dahliaBody.pointSize == 14)
            #expect(NSFont.dahliaHeadline.pointSize == 14)
            #expect(NSFont.dahliaSecondary.pointSize == 12)
            #expect(NSFont.dahliaTitle3.pointSize == 15)
            #expect(NSFontManager.shared.traits(of: .dahliaHeadline).contains(.boldFontMask))
        }

        @Test(arguments: [CGFloat(12), 14, 18])
        func sizesFollowTheBaseWhilePreservingTheirOffsets(baseSize: CGFloat) {
            #expect(DahliaTypography.size(relativeTo: baseSize) == baseSize)
            #expect(DahliaTypography.size(offset: -2, relativeTo: baseSize) == baseSize - 2)
            #expect(DahliaTypography.size(offset: 8, relativeTo: baseSize) == baseSize + 8)
        }

        @Test
        func baseSizeFollowsTheAppearanceSettingAndIgnoresUnlistedSizes() throws {
            let suiteName = "DahliaTypographyTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            #expect(DahliaTypography.baseSize(in: PreferencesAccess(defaults: defaults)) == 14)
            defaults.set(17, forKey: DahliaTypography.baseSizeUserDefaultsKey)
            #expect(DahliaTypography.baseSize(in: PreferencesAccess(defaults: defaults)) == 17)
            defaults.set(40, forKey: DahliaTypography.baseSizeUserDefaultsKey)
            #expect(DahliaTypography.baseSize(in: PreferencesAccess(defaults: defaults)) == 14)
        }

        @Test
        func meetingSidebarRowStyleDefaultsToStandard() {
            #expect(MeetingSidebarRowStyle.resolved(rawValue: "standard") == .standard)
            #expect(MeetingSidebarRowStyle.resolved(rawValue: "compact") == .compact)
            #expect(MeetingSidebarRowStyle.resolved(rawValue: "unknown") == .standard)
            #expect(MeetingSidebarRowStyle.standard.label == L10n.standard)
            #expect(MeetingSidebarRowStyle.compact.label == L10n.compact)
        }

        @Test
        @MainActor
        func projectTimestampAlwaysUsesGregorianCalendar() throws {
            let timeZone = try #require(TimeZone(secondsFromGMT: 9 * 60 * 60))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let date = try #require(calendar.date(from: DateComponents(
                year: 2026,
                month: 3,
                day: 29,
                hour: 10,
                minute: 23
            )))

            #expect(MeetingSidebarRow.projectTimestamp(for: date, timeZone: timeZone) == "2026-03-29 10:23")
        }

        @Test
        @MainActor
        func fixedSymbolsUseBodyStyleIndependentlyOfParentStyle() {
            func renderedSize(parentStyle: Font) -> CGSize {
                NSHostingView(rootView: VStack {
                    Image(systemName: "star.fill")
                        .dahliaFixedSymbol()
                }
                .font(parentStyle)).fittingSize
            }

            #expect(renderedSize(parentStyle: .caption) == renderedSize(parentStyle: .title))
        }

        @Test
        @MainActor
        func lightSecondaryTextMeetsNormalTextContrast() throws {
            let appearance = try #require(NSAppearance(named: .aqua))
            let color = resolved(DahliaDesign.secondaryTextNSColor, with: appearance)

            #expect(contrastAgainstWhite(color) >= 4.5)
        }

        @Test
        @MainActor
        func primaryButtonMeetsTextContrastInEveryEnabledState() throws {
            let appearances = try [
                NSAppearance.Name.aqua,
                .darkAqua,
                .accessibilityHighContrastAqua,
                .accessibilityHighContrastDarkAqua,
            ].map { try #require(NSAppearance(named: $0)) }
            let states: [DahliaDesign.Button.InteractionState] = [.normal, .hovered, .pressed]

            for theme in AppColorTheme.allCases {
                for appearance in appearances {
                    let foreground = resolved(DahliaDesign.Accent.onFill(theme), with: appearance)
                    for state in states {
                        let color = resolved(DahliaDesign.primaryButtonBackgroundNSColor(for: state, theme: theme), with: appearance)
                        #expect(contrast(color, against: foreground) >= 4.5, "\(theme) \(appearance.name.rawValue) \(state)")
                    }
                }
            }
        }

        @Test
        func sidebarHighlightStrengthensWithIncreasedContrast() {
            #expect(
                DahliaDesign.sidebarHighlightOpacity(for: .increased) >
                    DahliaDesign.sidebarHighlightOpacity(for: .standard)
            )
        }

        @MainActor
        private func resolved(_ color: NSColor, with appearance: NSAppearance) -> NSColor {
            var resolvedColor = color
            appearance.performAsCurrentDrawingAppearance {
                resolvedColor = color.usingColorSpace(.sRGB) ?? color
            }
            return resolvedColor
        }

        private func contrastAgainstWhite(_ color: NSColor) -> CGFloat {
            contrast(color, against: .white)
        }

        private func contrast(_ first: NSColor, against second: NSColor) -> CGFloat {
            let luminances = [first, second].map { color in
                relativeLuminance(color)
            }.sorted()
            return (luminances[1] + 0.05) / (luminances[0] + 0.05)
        }

        private func relativeLuminance(_ color: NSColor) -> CGFloat {
            let color = color.usingColorSpace(.sRGB) ?? color
            let components = [color.redComponent, color.greenComponent, color.blueComponent].map { component in
                component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * components[0] + 0.7152 * components[1] + 0.0722 * components[2]
        }
    }
#endif
