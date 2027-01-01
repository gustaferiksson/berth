import SwiftUI

struct RemoteProjectSection: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(\.horizontalSizeClass) private var sizeClass
    var selected: (mac: String, id: UUID)?
    let choose: (RemoteClient, UUID) -> Void

    var body: some View {
        let cardFill = Color(sizeClass == .compact ? .secondarySystemGroupedBackground : .tertiarySystemFill)

        ForEach(macs.clients, id: \.mac.id) { client in
            if !client.projects.isEmpty {
                Section {
                    ForEach(client.projects) { project in
                        let isSelected = selected?.mac == client.mac.id && selected?.id == project.id
                        let needsYou = !project.decisions.isEmpty || project.waiting

                        Button {
                            choose(client, project.id)
                        } label: {
                            ProjectRowLabel(project: project)
                                .contentShape(.rect)
                                .hoverEffect()
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 0, leading: SessionRow.inset, bottom: 0, trailing: SessionRow.inset))
                        .listRowSeparator(.hidden)
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.18) : needsYou ? cardFill : .clear)
                                .padding(.vertical, needsYou ? 2 : 0)
                                .padding(.horizontal, SessionRow.margin)
                        )
                        .accessibilityHint("Opens the project")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                } header: {
                    Text(macs.clients.count > 1 ? "Projects on \(client.mac.name)" : "Projects")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.secondary)
                        .textCase(nil)
                        .padding(.horizontal, SessionRow.inset - SessionRow.margin)
                }
                .listSectionMargins(.horizontal, 0)
            }
        }
    }
}

private struct ProjectRowLabel: View {
    let project: RemoteProject

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var markSize = 28.0

    var body: some View {
        let isAccessibility = dynamicTypeSize.isAccessibilitySize
        let needsYou = !project.decisions.isEmpty || project.waiting
        let progress = project.tasks.isEmpty ? nil : "\(project.tasks.count { $0.state == .done }) of \(project.tasks.count) tasks done"
        let detail = project.decisions.first ?? (project.waiting ? "Needs You" : progress)

        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "folder")
                .resizable()
                .scaledToFit()
                .frame(width: markSize * 0.5, height: markSize * 0.5)
                .foregroundStyle(Color.secondary)
                .frame(width: markSize * 0.78, height: markSize * 0.78)
                .background(Color.secondary.opacity(0.1), in: .circle)
                .frame(width: markSize, height: markSize)
                .accessibilityHidden(true)
                .overlay {
                    if needsYou {
                        Circle()
                            .strokeBorder(Color.orange, lineWidth: markSize / 12)
                            .accessibilityLabel("Needs you")
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .lineLimit(isAccessibility ? 2 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(needsYou ? Color.orange : .secondary)
                        .lineLimit(isAccessibility ? 3 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

struct RemoteProjectView: View {
    let client: RemoteClient
    let id: UUID
    let open: (String) -> Void
    let close: () -> Void

    @State private var openedPullRequest: OpenedPullRequest?
    @State private var isConfirmingRemoval = UserDefaults.standard.bool(forKey: "snapshotDemoRemoveProject")

    var body: some View {
        if let project = client.projects.first(where: { $0.id == id }) {
            let sending = client.pendingProjects[id] != nil
            let draft = Binding(get: { client.projectDrafts[id] ?? "" }, set: { client.projectDrafts[id] = $0 })
            ProjectTaskList(tasks: project.tasks, decisions: project.decisions) { pullRequest in
                ProjectPullRequestRow(pullRequest: pullRequest, offersItems: client.features.contains(RemoteItemFeature.name)) { repository in
                    openedPullRequest = OpenedPullRequest(repository: repository, number: pullRequest.number)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(project.name)
            .navigationDestination(item: $openedPullRequest) { opened in
                ItemDetailView(repository: opened.repository, number: opened.number, title: "Pull Request #\(String(opened.number))") {
                    openedPullRequest = nil
                }
                .id([opened.repository, String(opened.number), client.mac.id])
                .environment(client)
            }
            .onChange(of: id) { openedPullRequest = nil }
            .toolbar {
                if let session = project.sessionID {
                    Button("Open Session", systemImage: "text.bubble") { open(session) }
                }
                if client.canChangeProjects {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Remove Project", systemImage: "trash", role: .destructive) { isConfirmingRemoval = true }
                            .disabled(sending)
                    }
                    .confirmationDialog("Remove this project from Berth?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                        Button("Remove Project", role: .destructive) {
                            Task { if await client.removeProject(id) { close() } }
                        }
                    } message: {
                        Text("The folder and its sessions will stay on \(client.mac.name).")
                    }
                }
            }
            .safeAreaBar(edge: .bottom) {
                VStack(alignment: .leading) {
                    if client.state != .connected {
                        Text("Mac offline").foregroundStyle(.secondary)
                    }
                    if let error = client.projectErrors[id] { Text(error) }
                    HStack(alignment: .bottom) {
                        TextField("Message orchestrator", text: draft, axis: .vertical)
                            .lineLimit(1...6)
                            .textFieldStyle(.roundedBorder)
                            .disabled(sending)
                        Button(sending ? "Sending…" : "Send") { client.sendProjectDraft(id) }
                            .disabled(sending || client.state != .connected || project.waiting || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding()
            }
        } else {
            ContentUnavailableView("Project Unavailable", systemImage: "folder")
        }
    }
}

private struct OpenedPullRequest: Hashable {
    let repository: String
    let number: Int
}

private struct ProjectPullRequestRow: View {
    let pullRequest: RemotePullRequest
    let offersItems: Bool
    let open: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let parsed = Self.repository(from: pullRequest.url)
        let checks = ["Open", "Draft"].contains(pullRequest.state) ? pullRequest.checks : nil
        let stateText = pullRequest.state == "Unknown" ? nil : pullRequest.state
        let label = parsed.map { "\($0.name) #\(pullRequest.number)" } ?? "#\(pullRequest.number)"
        let accessibilityParts = [
            parsed.map { "\($0.name) pull request \(String(pullRequest.number))" } ?? "Pull request \(String(pullRequest.number))",
            stateText,
            checks.map(ChecksStyle.title),
        ].compactMap(\.self).joined(separator: ", ")

        if offersItems, let repository = parsed?.full {
            Button { open(repository) } label: {
                row(label: label, stateText: stateText, checks: checks, trailingSymbol: "chevron.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityParts)
            .accessibilityHint("Opens the pull request")
        } else if pullRequest.url.scheme == "https" {
            Link(destination: pullRequest.url) {
                row(label: label, stateText: stateText, checks: checks, trailingSymbol: "arrow.up.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityParts)
        } else {
            row(label: label, stateText: stateText, checks: checks, trailingSymbol: nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityParts)
        }
    }

    private func row(label: String, stateText: String?, checks: String?, trailingSymbol: String?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))

        return HStack(spacing: 6) {
            PullRequestGlyph(pullRequest: pullRequest)
                .accessibilityHidden(true)
            layout {
                Text(verbatim: label)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.middle)
                if let stateText {
                    Text(stateText)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if let checks {
                    HStack(spacing: 3) {
                        Image(systemName: ChecksStyle.symbol(checks))
                            .accessibilityHidden(true)
                        Text(ChecksStyle.title(checks))
                    }
                    .foregroundStyle(ChecksStyle.color(checks))
                    .fixedSize()
                }
            }
            Spacer(minLength: 0)
            if let trailingSymbol {
                Image(systemName: trailingSymbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
        .hoverEffect()
    }

    private static func repository(from url: URL) -> (full: String, name: String)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 4, parts[2] == "pull" else { return nil }

        return ("\(parts[0])/\(parts[1])", parts[1])
    }
}
