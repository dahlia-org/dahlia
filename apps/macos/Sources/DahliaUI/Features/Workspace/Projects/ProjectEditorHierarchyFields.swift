import DahliaFoundation
import SwiftUI

package struct ProjectEditorHierarchyFields: View {
    package let parentProjects: [ProjectOverviewItem]
    @Binding var parentProjectId: UUID?
    @Binding var projectType: ProjectType

    package var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Label(L10n.parentProject, systemImage: "folder")
                Spacer(minLength: 12)

                Picker(L10n.parentProject, selection: $parentProjectId) {
                    Text(L10n.workspaceRoot)
                        .font(.dahliaBody)
                        .tag(nil as UUID?)
                    ForEach(parentProjects) { project in
                        Text(project.projectName)
                            .font(.dahliaBody)
                            .tag(project.projectId as UUID?)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 220, alignment: .trailing)
            }
            .padding(12)

            Divider()

            HStack(spacing: 16) {
                Label(L10n.projectType, systemImage: "square.grid.2x2")
                Spacer(minLength: 12)

                if parentProjectId == nil {
                    Picker(L10n.projectType, selection: $projectType) {
                        ForEach(ProjectType.allCases, id: \.self) { type in
                            Text(L10n.projectTypeName(type))
                                .font(.dahliaBody)
                                .tag(type)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 220, alignment: .trailing)
                } else {
                    Label(L10n.subprojectTypeInheritanceHelp, systemImage: "arrow.triangle.branch")
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .frame(minWidth: 220, minHeight: 36, alignment: .leading)
                }
            }
            .padding(12)
        }
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: .rect(cornerRadius: DahliaDesign.Field.cornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DahliaDesign.Field.cornerRadius)
                .stroke(Color.secondary.opacity(0.2))
        }
    }

}
