import BerthCore
import BerthUI
import SwiftUI

struct TaskHoverMember: Identifiable {
    let session: SessionSummary
    let repository: String
    let state: RowState?
    let pullRequest: SessionPullRequest?

    var id: String { session.id }
}

struct TaskHoverTrigger: ViewModifier {
    let taskID: String
    let store: Store
    @State private var anchor: NSView?
    @State private var pending: Task<Void, Never>?
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @Environment(\.ghosttyTheme) private var theme

    func body(content: Content) -> some View {
        content
            .background(ViewAnchor { anchor = $0 })
            .onHover { isHovering in
                pending?.cancel()
                guard isHovering else {
                    HoverCardPanel.shared.hideSoon(owner: taskID)
                    return
                }
                guard Snapshot.output == nil else { return }

                pending = Task {
                    if !HoverCardPanel.shared.isShowing { try? await Task.sleep(for: .milliseconds(600)) }
                    guard !Task.isCancelled, !HoverCardPanel.shared.keepsShowing(owner: taskID),
                          let anchor, let window = anchor.window, !ItemPreviewPanel.shared.claimsHover,
                          let task = store.sessionTasks.first(where: { $0.id == taskID })
                    else { return }

                    HoverCardPanel.shared.show(
                        TaskHoverCard(task: task, members: store.hoverMembers(of: task), issueState: task.issue.flatMap { store.state(of: $0) })
                            .environment(\.ghosttyTheme, theme),
                        owner: taskID,
                        colorScheme: theme.isDark ? .dark : .light,
                        anchoredTo: anchor,
                        in: window,
                        position: sidebarPosition
                    )
                }
            }
    }
}

extension Store {
    func hoverMembers(of task: SessionTask) -> [TaskHoverMember] {
        let members = task.sessions.map { session in
            TaskHoverMember(
                session: session,
                repository: URL(filePath: repositoryRoots[session.checkout] ?? session.checkout).lastPathComponent,
                state: rowState(of: liveBySession[session.id]),
                pullRequest: pullRequests(of: session).first
            )
        }
        let needsYou = members.filter { if case .needsYou = $0.state { true } else { false } }
        return needsYou + members.filter { member in !needsYou.contains { $0.id == member.id } }
    }
}

struct TaskHoverCard: View {
    let task: SessionTask
    let members: [TaskHoverMember]
    let issueState: IssueState?
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.headline)
                    .lineLimit(4)
                if let issue = task.issue { issueRow(issue) }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(members.prefix(SessionHoverCard.visiblePullRequests)) { memberRow($0) }
                let hidden = members.count - SessionHoverCard.visiblePullRequests
                if hidden > 0 {
                    Text("\(hidden) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            footer
        }
        .frame(width: 276, alignment: .leading)
        .padding(SessionHoverCard.contentPadding)
    }

    private func issueRow(_ issue: IssueRef) -> some View {
        Label { Text(verbatim: "\(issue.repository)#\(issue.number)") } icon: { OcticonImage(Octicon(issueState)).foregroundStyle(issueState.color(in: theme)) }
            .labelStyle(CompactLabel())
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func memberRow(_ member: TaskHoverMember) -> some View {
        let session = member.session
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: "circle.fill")
                .accessibilityHidden(true)
                .font(.system(size: 7))
                .foregroundStyle(dotColor(member.state))
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(age(since: session.lastPrompt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    Text(verbatim: member.repository)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(theme.merged.opacity(0.85))
                    if let branch = session.branch {
                        Text(verbatim: branch)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(theme.branch.opacity(0.85))
                    }
                    if let item = member.pullRequest {
                        Spacer(minLength: 0)
                        Text(verbatim: "#\(item.number) \(item.state.rawValue)")
                            .foregroundStyle(item.state.color(in: theme))
                            .fixedSize()
                    }
                }
                .font(.caption)
            }
        }
    }

    private func dotColor(_ state: RowState?) -> Color {
        if case .needsYou = state { return theme.needsYou }
        if state == .working { return theme.working }
        if state == .waitingOnTasks { return theme.working.opacity(0.5) }
        if state == .runningShell { return theme.shellAttached }
        return Color.secondary.opacity(0.35)
    }

    private var footer: some View {
        let latest = task.sessions.map(\.lastPrompt).max() ?? .distantPast
        return Text("^[\(task.sessions.count) session](inflect: true), last activity \(latest.formatted(.relative(presentation: .named)))")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
