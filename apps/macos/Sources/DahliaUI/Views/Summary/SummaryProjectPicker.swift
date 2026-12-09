import DahliaFoundation
import SwiftUI

package struct SummaryProjectPicker: View {
    package let projects: [FlatProjectRow]
    @Binding var selection: UUID?

    package var body: some View {
        Picker(L10n.project, selection: $selection) {
            Text(L10n.noProject)
                .font(.dahliaBody)
                .tag(nil as UUID?)

            ForEach(projects) { project in
                Text(project.name)
                    .font(.dahliaBody)
                    .tag(project.id as UUID?)
            }
        }
        .pickerStyle(.menu)
    }

}
