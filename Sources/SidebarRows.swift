import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI

struct SessionRow: View {
    struct TaskPresentation {
        let detail: TaskRowDetail
        let showsPullRequest: Bool
    }

    enum Style {
        case list, card, cardMember
    }

    let session: SessionSummary
    let row: SidebarRowState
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
    var isHistory = false
    let handoff: HandoffLink?
    var taskPresentation: TaskPresentation?
    var waitingChildren = 0
    var takenOver: [TakenOverDelegate] = []
    let showsLockedNotice: Bool
    var style = Style.list
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.showsRowActions) private var showsActions
    @Environment(\.sidebarSecondLine) private var secondLine
    private static let columnSpacing = 6.0

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Group {
            if style == .card {
                cardContent
            } else if style == .cardMember {
                titleLine
            } else if isHistory {
                historyContent
            } else {
                taskContent(taskPresentation ?? loosePresentation)
            }
        }
        .frame(height: style == .cardMember || style == .list && isHistory && secondLine.isEmpty ? SidebarRowLayout.oneLineHeight : SidebarRowLayout.twoLineHeight)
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
        return TaskPresentation(detail: detail, showsPullRequest: true)
    }

    private var state: RowState? {
        let own = row.status
        if case .needsYou = own { return own }
        return waitingChildren > 0 ? .needsYou(waitingChildren == 1 ? "a delegate is waiting" : "\(waitingChildren) delegates are waiting") : own
    }

    private func taskContent(_ presentation: TaskPresentation) -> some View {
        let detail = presentation.detail
        let metadata = [detail.taskTitle, detail.repository, taskPresentation == nil ? session.recap : nil].compactMap(\.self).joined(separator: " · ")
        let caption = Text(verbatim: metadata)
        let details = detail.branch.map { branch in
            let separator = metadata.isEmpty ? "" : " · "
            return Text("\(caption)\(separator)\(Text(verbatim: branch).monospaced().foregroundStyle(.tertiary))")
        } ?? caption
        return VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            titleLine
            details
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, StatusSlot.width + Self.columnSpacing)
                .frame(height: SidebarRowLayout.extraLineHeight)
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            titleLine
            liveLine
                .padding(.leading, StatusSlot.width + Self.columnSpacing)
                .frame(height: SidebarRowLayout.extraLineHeight)
        }
    }

    private var liveLine: LiveLineText {
        let prefix = SecondLinePrefix(project: secondLine.showsProject ? projectName : nil, branch: secondLine.showsBranch ? session.branch : nil)
        let own = row.status
        if case let .needsYou(reason) = own {
            let request = if case let .waitsFor(text) = row.line { text } else { LiveLine.request(reason) }
            return LiveLineText(prefix: prefix, text: request, tone: .needsYou)
        }
        if case .needsYou = state {
            return LiveLineText(prefix: prefix, text: waitingChildren == 1 ? "A delegate needs you" : "\(waitingChildren) delegates need you", tone: .needsYou)
        }
        if own == .compacting { return LiveLineText(prefix: prefix, text: "Compacting the conversation", tone: .working, phase: breathingPhase(for: "\(session.id)")) }
        if own == .working || own == .waitingOnTasks {
            let doing: String? = if let wait = row.wait { wait.title } else if case let .doing(text) = row.line { text } else { nil }
            return LiveLineText(prefix: prefix, text: doing ?? session.recap ?? "Working", tone: .working, phase: breathingPhase(for: "\(session.id)"))
        }
        guard let recap = session.recap else { return LiveLineText(prefix: prefix.isEmpty ? SecondLinePrefix(project: projectName, branch: session.branch) : prefix, text: nil, tone: .settled) }

        return LiveLineText(prefix: prefix, text: recap, tone: .settled)
    }

    private var titleLine: some View {
        HStack(spacing: Self.columnSpacing) {
            StatusSlot(mark: .harness(session.agent.harness), state: state, isUnread: isUnread, isOpen: isOpen, isControlled: isControlled, handoffSource: handoff?.source.harness, breathingPhase: breathingPhase(for: "\(session.id)"))
            titleContent
            Spacer(minLength: 0)
            flagsAndContext
            pullRequestOrWatch(state: state)
            ageAndActions
        }
        .frame(height: SidebarRowLayout.titleLineHeight)
    }

    private var historyContent: some View {
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            titleLine
            if !secondLine.isEmpty {
                SecondLineText(prefix: SecondLinePrefix(project: secondLine.showsProject ? projectName : nil, branch: secondLine.showsBranch ? session.branch : nil), text: secondLine.showsActivity ? session.recap : nil, tint: .secondary)
                    .font(.caption)
                    .padding(.leading, StatusSlot.width + Self.columnSpacing)
                    .frame(height: SidebarRowLayout.extraLineHeight)
            }
        }
    }

    private var projectName: String {
        URL(filePath: store.repositoryRoots[session.checkout] ?? session.checkout).lastPathComponent
    }

    private var titleContent: some View {
        HStack(spacing: Self.columnSpacing) {
            RowTitle(title: session.title, isUnread: isUnread, help: issue.map { "Issue \($0.repository)#\(String($0.number))" })
            if let suggestion {
                RowGlyph(symbol: "sparkle", title: suggestion)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue([session.agent.harness.isOptIn ? session.agent.harness.name : nil, isLocked ? "locked, running in another terminal" : nil].compactMap(\.self).joined(separator: ", "))
    }

    @ViewBuilder private var flagsAndContext: some View {
        if isFlagged { RowGlyph(symbol: "flag.fill", title: "Flagged", color: theme.closed) }
        if isLocked {
            RowGlyph(symbol: "lock.fill", title: "Running in another terminal")
                .accessibilityHidden(true)
        }
        if let context, let window = ringWindow { ContextRing(context: context, window: window) }
        ForEach(takenOver) { delegate in
            Button { store.openTakenOver(delegate.id) } label: {
                HarnessBadge(harness: delegate.harness, size: 14, ring: delegate.isWaiting ? theme.needsYou : nil)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help("Open “\(delegate.title)”")
            .accessibilityLabel("Open \(delegate.title)")
        }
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
    var isCard = false
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let states = isExpanded ? [] : memberIDs.filter { !store.isDelegate($0) }.compactMap { store.rowState(of: .session($0)).status }
        let state = states.first { if case .needsYou = $0 { true } else { false } } ?? states.first { $0 == .working || $0 == .compacting || $0 == .waitingOnTasks } ?? states.first
        let isUnread = !isExpanded && state == nil && memberIDs.contains { store.rowState(of: .session($0)).isUnread }
        let pullRequest = store.rowState(of: .task(task.id)).sharedPullRequest
        let repositories = TaskRowDetail.repositoryNames(of: task.sessions, repositoryRoots: store.repositoryRoots)
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                if state != nil || isUnread {
                    StatusSlot(mark: .symbol("square.stack.3d.up"), state: state, isUnread: isUnread, isOpen: true, breathingPhase: breathingPhase(for: "\(task.id)"))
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
                if !isCard, let issue = task.issue {
                    Text(verbatim: "#\(issue.number)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Spacer(minLength: 0)
                if isCard, let issue = task.issue {
                    Text(verbatim: "#\(issue.number)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if isOneLine, let pullRequest {
                    SidebarPullRequestTag(pullRequest: pullRequest)
                }
                if !isExpanded {
                    Text(memberIDs.count, format: .number)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityLabel("^[\(memberIDs.count) session](inflect: true)")
                }
                if !isCard {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.tertiary)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            if !isOneLine {
                HStack(spacing: 6) {
                    Text(verbatim: repositories.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let pullRequest {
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
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let checks = [.open, .draft].contains(pullRequest.state) && pullRequest.checks != .passed ? pullRequest.checks : nil
        let label = "Show pull request #\(pullRequest.number), \(pullRequest.state.rawValue)\(checks.map { ", checks \($0.rawValue)" } ?? "")\(more > 0 ? (isMoreAtLeast ? ", \(more) or more other pull requests on this session" : ", \(more) more on this session") : "")"
        return Button { store.reveal(pullRequest) } label: {
            OcticonImage(Octicon(pullRequest.state))
                .foregroundStyle(pullRequest.state.color(in: theme))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .fixedSize()
        .help(label)
        .accessibilityLabel(label)
        .contextMenu { pullRequest.link.map { RevealMenu(.pullRequest($0)) } }
        .modifier(ItemPreviewTrigger(reference: ItemReference(url: pullRequest.url), placement: .sidebar, store: store))
    }
}

struct TabRow: View {
    let tab: Tab
    var status: RowState?
    var watch: PullRequestWatch?
    var waitingChildren = 0
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let state: RowState? = if case .needsYou = status { status } else if waitingChildren > 0 { .needsYou(waitingChildren == 1 ? "a delegate is waiting" : "\(waitingChildren) delegates are waiting") } else { status }
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                StatusSlot(mark: tab.kind == .shell ? .symbol("apple.terminal") : .harness(tab.agent.harness), state: state, isUnread: false, isOpen: true, isControlled: store.controlledTabs.contains(tab.id), breathingPhase: breathingPhase(for: "\(tab.id)"))
                RowTitle(title: tab.title(terminalTitle: tab.label.title, sessionTitle: store.sessionTitle(of: tab)))
                    .frame(maxWidth: .infinity, alignment: .leading)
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

private struct LiveLineText: View {
    enum Tone {
        case needsYou, working, settled
    }

    var prefix = SecondLinePrefix()
    let text: String?
    let tone: Tone
    var phase = 0.0
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        line(tint: tone == .needsYou ? theme.needsYou : Color.secondary)
            .opacity(tone == .working && !reduceMotion ? 0 : 1)
            .overlay {
                if tone == .working, !reduceMotion {
                    Breathing(period: 4, low: 0.75, phase: phase, isAnimating: true) {
                        line(tint: Color.secondary)
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(tint: Color) -> some View {
        SecondLineText(prefix: prefix, text: text, tint: tint)
            .font(.subheadline)
    }
}

private struct SecondLinePrefix {
    var project: String?
    var branch: String?

    var isEmpty: Bool { project == nil && branch == nil }
}

private extension String {
    func middleTruncated(to limit: Int) -> String {
        guard count > limit else { return self }

        return "\(prefix(limit / 2))…\(suffix(limit - limit / 2 - 1))"
    }
}

private struct SecondLineText: View {
    let prefix: SecondLinePrefix
    let text: String?
    let tint: Color
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if let project = prefix.project {
                Text(verbatim: project.middleTruncated(to: 18))
                    .foregroundStyle(theme.merged.opacity(0.85))
                    .lineLimit(1)
            }
            if let branch = prefix.branch {
                Text(verbatim: branch.middleTruncated(to: 16))
                    .foregroundStyle(theme.branch.opacity(0.85))
                    .lineLimit(1)
            }
            if let text {
                Text(verbatim: text)
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
        }
    }
}

private struct RowTitle: View {
    let title: String
    var isUnread = false
    var help: String?

    var body: some View {
        let text = Text(title)
            .font(.body.weight(isUnread ? .semibold : .regular))
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .truncationMode(.tail)
        if let help {
            text.help(help)
        } else {
            text
        }
    }
}
