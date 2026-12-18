import DahliaFoundation
import SwiftUI

struct EmptyMeetingTab<Header: View>: View {
    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    let pageHeader: Header
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    pageHeader
                    Spacer(minLength: 0)
                    ContentUnavailableView {
                        Label(title, systemImage: systemImage)
                    } description: {
                        Text(message)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: mainContentWidth.maxWidth, minHeight: viewport.size.height)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
