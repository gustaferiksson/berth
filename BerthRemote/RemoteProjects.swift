import SwiftUI

struct ListedProject: Identifiable {
    static let groupID = "projects"

    let project: RemoteProject
    let client: RemoteClient
    let session: RemoteSession
    let isListed: Bool

    var id: RemoteSession.ID { session.id }

    /// A session that isn't listed refuses prompts until the Mac has opened it.
    var needsOpening: Bool {
        !isListed || !session.isOpen && !session.isLocked && client.state == .connected && client.features.contains(RemoteProjectFeature.openName)
    }
}

extension RemoteProject {
    var needsYou: Bool { waiting || !decisions.isEmpty }

    /// Stands in for a session without a message, which the Mac doesn't list.
    var unlistedSession: RemoteSession {
        let remoteAgent = switch agent {
        case "codex": RemoteAgent(name: "Codex", asset: "HarnessCodex", canChangeSettings: false, canAttach: true, canRunBash: true)
        case "antigravity": RemoteAgent(name: "Antigravity", asset: "HarnessAntigravity", canChangeSettings: false, canAttach: true, canRunBash: true)
        default: RemoteAgent.legacyClaude
        }
        return RemoteSession(id: sessionID ?? id.uuidString, title: name, folder: folder ?? "", branch: nil, lastActivity: .distantPast, status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false, agent: remoteAgent)
    }
}

extension RemoteMacs {
    var projects: [ListedProject] {
        var seen = Set<RemoteSession.ID>()
        return clients.flatMap { client in
            client.projects.map { project in
                let session = client.groups.lazy.flatMap(\.sessions).first { $0.id == project.sessionID }
                return ListedProject(project: project, client: client, session: session ?? project.unlistedSession, isListed: session != nil)
            }
        }
        .filter { seen.insert($0.id).inserted }
    }
}

struct ProjectPullRequest: Hashable {
    let repository: String
    let number: Int

    init?(url: URL) {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 4, parts[2] == "pull", let number = Int(parts[3]) else { return nil }

        repository = "\(parts[0])/\(parts[1])"
        self.number = number
    }
}

struct ProjectPullRequestRow: View {
    let pullRequest: RemotePullRequest
    let open: (ProjectPullRequest) -> Void

    @Environment(RemoteClient.self) private var client
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let item = ProjectPullRequest(url: pullRequest.url)
        let name = item?.repository.split(separator: "/").last.map(String.init)
        let state = pullRequest.state == "Unknown" ? nil : pullRequest.state
        let checks = ["Open", "Draft"].contains(pullRequest.state) ? pullRequest.checks : nil
        let label = [name ?? "Pull request", String(pullRequest.number), state, checks.map(ChecksStyle.title)].compactMap(\.self).joined(separator: ", ")

        if let item, client.features.contains(RemoteItemFeature.name) {
            Button { open(item) } label: { row(name: name, state: state, checks: checks, trailingSymbol: "chevron.right") }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityHint("Opens the pull request")
        } else if pullRequest.url.scheme == "https" {
            Link(destination: pullRequest.url) { row(name: name, state: state, checks: checks, trailingSymbol: "arrow.up.right") }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
        }
    }

    private func row(name: String?, state: String?, checks: String?, trailingSymbol: String) -> some View {
        let isAccessibility = dynamicTypeSize.isAccessibilitySize
        let layout = isAccessibility ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))

        return HStack(spacing: 6) {
            PullRequestGlyph(pullRequest: pullRequest)
            layout {
                Text(verbatim: "\(name.map { "\($0) " } ?? "")#\(pullRequest.number)")
                    .lineLimit(isAccessibility ? nil : 1)
                    .truncationMode(.middle)
                if let state {
                    Text(state)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: !isAccessibility, vertical: true)
                }
                if let checks {
                    HStack(spacing: 3) {
                        if !isAccessibility {
                            Image(systemName: ChecksStyle.symbol(checks))
                                .accessibilityHidden(true)
                        }
                        Text(ChecksStyle.title(checks))
                    }
                    .foregroundStyle(ChecksStyle.color(checks))
                    .fixedSize(horizontal: !isAccessibility, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: trailingSymbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
        .hoverEffect()
    }
}
