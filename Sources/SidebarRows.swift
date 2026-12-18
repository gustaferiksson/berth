import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI

struct SessionRow: View {
    struct TaskPresentation {
        let detail: TaskRowDetail
        let isAgentStarted: Bool
        let showsPullRequest: Bool
    }

    let session: SessionSummary
    let live: LiveSession?
    let watch: PullRequestWatch?
    let isOpen: Bool
    var isControlled = false
    let isLocked: Bool
    let isUnread: Bool
    let isFlagged: Bool
    let context: SessionContext?
    let pullRequest: PullRequest?
    let morePullRequests: Int
    let isMorePullRequestsAtLeast: Bool
    let suggestion: String?
    let issue: IssueRef?
    let isArchived: Bool
    var history: HistoryRowLine?
    let handoff: HandoffLink?
    var taskPresentation: TaskPresentation?
    var waitingChildren = 0
    let showsLockedNotice: Bool
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.showsRowActions) private var showsActions
    private static let columnSpacing = 6.0

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Group {
            if let history {
                historyContent(history)
            } else {
                taskContent(taskPresentation ?? loosePresentation)
            }
        }
        .frame(height: history == .off ? SidebarRowLayout.oneLineHeight : SidebarRowLayout.twoLineHeight)
        .popover(isPresented: Binding(get: { showsLockedNotice }, set: { if !$0 { store.lockedSessionID = nil } }), arrowEdge: .trailing) {
            Text("“\(session.title)” is running in another terminal. Quit it there to open it here, so the transcript isn’t written by two processes.")
                .font(.callout)
                .frame(width: 280)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
        }
    }

    private var loosePresentation: TaskPresentation {
        let detail = TaskRowDetail(session: session, peers: [], repositoryRoots: store.repositoryRoots, hasPullRequest: pullRequest != nil, taskTitle: nil, isInNeedsAttention: false)
        return TaskPresentation(detail: detail, isAgentStarted: false, showsPullRequest: true)
    }

    private func taskContent(_ presentation: TaskPresentation) -> some View {
        let state = store.rowState(of: live)
        let detail = presentation.detail
        let metadata = [detail.taskTitle, detail.repository, taskPresentation == nil ? session.recap : nil].compactMap(\.self).joined(separator: " · ")
        let caption = Text(verbatim: metadata)
        let details = detail.branch.map { branch in
            let separator = metadata.isEmpty ? "" : " · "
            return Text("\(caption)\(separator)\(Text(verbatim: branch).monospaced().foregroundStyle(.tertiary))")
        } ?? caption
        return VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: Self.columnSpacing) {
                StatusSlot(state: state, isUnread: isUnread, isOpen: isOpen, isControlled: isControlled)
                titleContent
                if let handoff { handoffButton(handoff) }
                Spacer(minLength: 0)
                flagsAndContext
                ageAndActions
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            HStack(spacing: Self.columnSpacing) {
                if presentation.isAgentStarted {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                        .help("Started by an agent")
                        .accessibilityLabel("Started by an agent")
                }
                if let agent = detail.agent { HarnessGlyph(harness: agent.harness) }
                details
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                pullRequestOrWatch(state: state)
            }
            .padding(.leading, StatusSlot.width + Self.columnSpacing)
            .frame(height: SidebarRowLayout.extraLineHeight)
        }
    }

    private func historyContent(_ line: HistoryRowLine) -> some View {
        let state = store.rowState(of: live)
        return VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: Self.columnSpacing) {
                StatusSlot(state: state, isUnread: isUnread, isOpen: isOpen, isControlled: isControlled)
                titleContent
                if let handoff { handoffButton(handoff) }
                Spacer(minLength: 0)
                flagsAndContext
                pullRequestOrWatch(state: state)
                ageAndActions
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            if line != .off {
                Text(verbatim: historyDetail(line) ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, StatusSlot.width + Self.columnSpacing)
                    .frame(height: SidebarRowLayout.extraLineHeight)
            }
        }
    }

    private func historyDetail(_ line: HistoryRowLine) -> String? {
        if line == .activity { return session.recap }

        let project = URL(filePath: store.repositoryRoots[session.checkout] ?? session.checkout).lastPathComponent
        if line == .project { return project }
        if line == .branch { return session.branch }
        return [project, session.branch].compactMap(\.self).joined(separator: " · ")
    }

    private var titleContent: some View {
        HStack(spacing: Self.columnSpacing) {
            RowTitle(title: session.title, isUnread: isUnread, isSecondary: history != nil && !isUnread, help: issue.map { "Issue \($0.repository)#\(String($0.number))" })
            if let suggestion {
                RowGlyph(symbol: "sparkle", title: suggestion)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue([session.agent.harness.isOptIn ? session.agent.harness.name : nil, isLocked ? "locked, running in another terminal" : nil].compactMap(\.self).joined(separator: ", "))
    }

    private func handoffButton(_ link: HandoffLink) -> some View {
        Button { store.reveal(.session(link.sessionID)) } label: {
            HStack(spacing: 2) {
                Image(link.source.harness.asset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 12, height: 12)
                Image(systemName: "arrow.right")
                    .font(.system(size: 8))
                    .foregroundStyle(Color.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Continued from \(link.source.name)")
        .accessibilityLabel("Continued from \(link.source.name)")
    }

    @ViewBuilder private var flagsAndContext: some View {
        if waitingChildren > 0 { WaitingChildrenBadge(count: waitingChildren, color: theme.needsYou) }
        if isFlagged { RowGlyph(symbol: "flag.fill", title: "Flagged", color: theme.closed) }
        if isLocked {
            RowGlyph(symbol: "lock.fill", title: "Running in another terminal")
                .accessibilityHidden(true)
        }
        if let context, let window = ringWindow { ContextRing(context: context, window: window) }
    }

    private var ringWindow: Int? {
        guard let context, let window = context.window, window > 0, Double(context.tokens) / Double(window) >= 0.7 else { return nil }

        return window
    }

    @ViewBuilder
    private func pullRequestOrWatch(state: RowState?) -> some View {
        if let watch, state == nil {
            RowGlyph(symbol: "eye", title: watch.title)
        } else if let pullRequest, taskPresentation?.showsPullRequest != false {
            SidebarPullRequestTag(pullRequest: pullRequest, more: morePullRequests, isMoreAtLeast: isMorePullRequestsAtLeast)
        }
    }

    private var ageAndActions: some View {
        ZStack(alignment: .trailing) {
            Text(age(since: session.lastPrompt))
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .opacity(showsActions ? 0 : 1)
                .animation(.easeOut(duration: 0.12), value: showsActions)
                .allowsHitTesting(!showsActions)
                .accessibilityHidden(showsActions)

            HStack(spacing: 6) { actions }
                .opacity(showsActions ? 1 : 0)
                .allowsHitTesting(showsActions)
                .accessibilityHidden(!showsActions)
        }
        .frame(minWidth: 14, alignment: .trailing)
        .fixedSize()
    }

    @ViewBuilder private var actions: some View {
        if isArchived {
            RowActionButton(title: "Mark as Not Done", symbol: "arrow.uturn.backward") { store.unarchive(session.id) }
        } else {
            RowActionButton(title: "Mark as Done", symbol: "checkmark") { store.archive(session.id) }
        }
    }
}

struct RepoAndBranch: View {
    let checkout: String
    let branch: String?
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let repo = Text(verbatim: URL(filePath: checkout).lastPathComponent)
        let details = branch.map { branch in
            Text("\(repo) · \(Text(verbatim: branch).foregroundStyle(theme.branch.opacity(0.8)))")
        } ?? repo

        return details
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

struct TaskRow: View {
    let task: SessionTask
    let memberIDs: [String]
    let isExpanded: Bool
    var isOneLine = false
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let states = isExpanded ? [] : memberIDs.filter { !store.isDelegate($0) }.compactMap { store.rowState(of: store.liveBySession[$0]) }
        let state = states.first { if case .needsYou = $0 { true } else { false } } ?? states.first { $0 == .working || $0 == .compacting || $0 == .waitingOnTasks } ?? states.first
        let isUnread = !isExpanded && state == nil && memberIDs.compactMap { store.sessionsByID[$0] }.contains(where: store.isUnread)
        let repositories = TaskRowDetail.repositoryNames(of: task.sessions, repositoryRoots: store.repositoryRoots)
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                if state != nil || isUnread {
                    StatusSlot(state: state, isUnread: isUnread)
                } else {
                    Image(systemName: "square.stack.3d.up")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: StatusSlot.width)
                        .accessibilityHidden(true)
                }
                Text(task.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let issue = task.issue {
                    Text(verbatim: "#\(issue.number)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Spacer(minLength: 0)
                if isOneLine, let pullRequest = store.sharedSidebarPullRequests[task.id] {
                    SidebarPullRequestTag(pullRequest: pullRequest)
                }
                if !isExpanded {
                    Text(memberIDs.count, format: .number)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityLabel("^[\(memberIDs.count) session](inflect: true)")
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.tertiary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            if !isOneLine {
                HStack(spacing: 6) {
                    Text(verbatim: repositories.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let pullRequest = store.sharedSidebarPullRequests[task.id] {
                        SidebarPullRequestTag(pullRequest: pullRequest)
                    }
                }
                .padding(.leading, StatusSlot.width + 6)
                .frame(height: SidebarRowLayout.extraLineHeight)
            }
        }
        .frame(height: isOneLine ? SidebarRowLayout.oneLineHeight : SidebarRowLayout.twoLineHeight)
        .help(isExpanded ? "Collapse task" : "Expand task")
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
        .accessibilityElement(children: .combine)
    }
}

private struct SidebarPullRequestTag: View {
    let pullRequest: PullRequest
    var more = 0
    var isMoreAtLeast = false
    @Environment(Store.self) private var store

    var body: some View {
        var pullRequest = pullRequest
        if pullRequest.checks == .passed { pullRequest.checks = nil }
        let checks = [.open, .draft].contains(pullRequest.state) ? pullRequest.checks : nil
        let label = "Open pull request #\(pullRequest.number), \(pullRequest.state.rawValue)\(checks.map { ", checks \($0.rawValue)" } ?? "")\(more > 0 ? (isMoreAtLeast ? ", \(more) or more other pull requests on this session" : ", \(more) more on this session") : "")"
        return PullRequestTag(pullRequest: pullRequest, more: more, isMoreAtLeast: isMoreAtLeast)
            .fixedSize()
            .accessibilityLabel(label)
            .modifier(ItemPreviewTrigger(reference: ItemReference(url: pullRequest.url), placement: .sidebar, store: store))
    }
}

struct TabRow: View {
    let tab: Tab
    let live: LiveSession?
    var watch: PullRequestWatch?
    var waitingChildren = 0
    @ObservedObject var terminal: TerminalViewState
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let state = store.rowState(of: live)
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                StatusSlot(state: state, isUnread: false, isOpen: tab.kind != .shell, isTerminal: tab.kind == .shell, isControlled: store.controlledTabs.contains(tab.id))
                RowTitle(title: tab.title(terminalTitle: terminal.title, sessionTitle: store.sessionTitle(of: tab)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if waitingChildren > 0 { WaitingChildrenBadge(count: waitingChildren, color: theme.needsYou) }
                if let watch, state == nil {
                    Spacer(minLength: 0)
                    RowGlyph(symbol: "eye", title: watch.title)
                }
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            Text(verbatim: URL(filePath: tab.folder).lastPathComponent)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.leading, StatusSlot.width + 6)
                .frame(height: SidebarRowLayout.extraLineHeight)
        }
        .frame(height: SidebarRowLayout.twoLineHeight)
        .accessibilityValue(tab.agent.harness.isOptIn ? tab.agent.harness.name : "")
    }
}

struct ChildRow: View {
    let title: String
    let harness: Harness
    let since: Date
    let isNested: Bool

    var body: some View {
        HStack(spacing: 6) {
            HarnessGlyph(harness: harness)
                .frame(width: StatusSlot.width)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(age(since: since))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, isNested ? StatusSlot.width + 6 : 0)
        .frame(height: SidebarRowLayout.childHeight)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(harness.name) agent")
    }
}

private struct RowTitle: View {
    let title: String
    var isUnread = false
    var isSecondary = false
    var help: String?

    var body: some View {
        let text = Text(title)
            .font(.body.weight(isUnread ? .semibold : .regular))
            .foregroundStyle(isSecondary ? Color.secondary : Color.primary)
            .lineLimit(1)
            .truncationMode(.tail)
        if let help {
            text.help(help)
        } else {
            text
        }
    }
}
