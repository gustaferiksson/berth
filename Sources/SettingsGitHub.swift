import AppKit
import BerthCore
import os
import SwiftUI

struct GitHubSettings: View {
    @Environment(Store.self) private var store
    @AppStorage(ProjectsModel.enabledKey) private var isEnabled = false
    @AppStorage(ProjectsModel.allowsEditingKey) private var allowsEditing = false

    var body: some View {
        SettingsForm(page: .github, hidden: isEnabled ? [] : [.projectList], footers: [.projectsAllowsEditing: Text(ProjectQueries.writeScopeCommand).fontDesign(.monospaced)]) { id in
            switch id {
            case .projectsEnabled:
                Toggle(isOn: $isEnabled) { SettingLabel(id) }
                    .onChange(of: isEnabled) {
                        if isEnabled { store.projects.refreshList() }
                    }
                    .settingRow(id, key: ProjectsModel.enabledKey)

            case .projectList:
                projectNotice
                    .settingRow(id)
                projectRows

            case .projectsAllowsEditing:
                Toggle(isOn: $allowsEditing) { SettingLabel(id) }
                    .disabled(!isEnabled)
                    .settingRow(id, key: ProjectsModel.allowsEditingKey)

            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var projectRows: some View {
        let groups = Dictionary(grouping: store.projects.availableProjects, by: \.ownerLogin)
        ForEach(groups.keys.sorted(), id: \.self) { owner in
            Text(owner)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(groups[owner] ?? [], id: \.id) { project in
                Toggle(isOn: Binding {
                    let shown = store.projects.selectedIDs.contains(project.id)
                    if store.persistsTabs, let stored = ProjectsModel.storedSelection(), stored.contains(project.id) != shown {
                        projectsLog.info("row \(project.id, privacy: .public) shows \(shown) but stored selection says \(!shown)")
                    }
                    return shown
                } set: { selected in
                    store.projects.select(project.id, isSelected: selected, persists: store.persistsTabs)
                }) {
                    Text(project.title)
                    Text(verbatim: "\(project.ownerLogin) / #\(project.number)")
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    @ViewBuilder private var projectNotice: some View {
        switch store.projects.state {
        case .loading:
            ProgressView("Loading projects")
                .controlSize(.small)

        case .needsScope:
            VStack(alignment: .leading, spacing: 8) {
                Label("Berth needs the read:project permission", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(.orange)
                HStack {
                    Text(ProjectQueries.refreshScopeCommand)
                        .fontDesign(.monospaced)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ProjectQueries.refreshScopeCommand, forType: .string)
                    }
                }
                Text("Run it in a terminal, then come back. Berth never runs it for you.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .noCLI:
            LabeledContent {
                Button("Retry") { store.projects.refreshList() }
            } label: {
                Text("Install the GitHub CLI (gh) and sign in")
            }

        case .failed:
            LabeledContent {
                Button("Retry") { store.projects.refreshList() }
            } label: {
                Text("Couldn’t reach GitHub")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .off, .ready:
            Text(store.projects.availableProjects.isEmpty ? "No projects available" : SettingsIndex.entry(.projectList).detail)
                .foregroundStyle(.secondary)
        }
    }
}
