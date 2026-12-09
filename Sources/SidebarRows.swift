import BerthCore
import GhosttyTerminal
import SwiftUI

extension EnvironmentValues {
    @Entry var showsRowActions = false
    @Entry var sessionRowLayout = SessionRowLayout.standard
}

extension SessionRowElement {
    var rowPriority: Double {
        switch self {
        case .title, .repository, .statusText: 1
        case .space: -1
        default: 0
        }
    }
}

enum SidebarRowLayout {
    static let horizontalInset = 16.0
    static let titleLineHeight = 16.0
    static let extraLineHeight = 14.0
    static let verticalPadding = 8.0
    static let lineGap = 1.0
    static let twoLineHeight = titleLineHeight + lineGap + extraLineHeight + verticalPadding * 2
    static let terminalHeight = 28.0

    static func height(for layout: SessionRowLayout) -> Double {
        titleLineHeight + (extraLineHeight + lineGap) * Double(layout.extraLineCount) + verticalPadding * 2
    }
}

struct SessionRow: View {
    struct TaskPresentation {
        let detail: TaskRowDetail
        let isAgentStarted: Bool
        let showsPullRequest: Bool
    }

    let session: SessionSummary
    let projectName: String?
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
    let isSnoozed: Bool
    let handoff: HandoffLink?
    var taskPresentation: TaskPresentation?
    @Binding var showsLockedNotice: Bool
    @Environment(\.sessionRowLayout) private var layout
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.showsRowActions) private var showsActions
    private static let columnSpacing = 6.0

    var body: some View {
        Group {
            if let taskPresentation {
                taskContent(taskPresentation)
            } else {
                content
            }
        }
        .frame(height: taskPresentation == nil ? SidebarRowLayout.height(for: layout) : SidebarRowLayout.twoLineHeight)
        .popover(isPresented: $showsLockedNotice, arrowEdge: .trailing) {
            Text("“\(session.title)” is running in another terminal. Quit it there to open it here, so the transcript isn’t written by two processes.")
                .font(.callout)
                .frame(width: 280)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            if !layout.above.isEmpty {
                line(in: .above)
                    .frame(height: SidebarRowLayout.extraLineHeight)
            }
            titleLines
                .frame(height: SidebarRowLayout.titleLineHeight)
            if !layout.below.isEmpty {
                line(in: .below)
                    .frame(height: SidebarRowLayout.extraLineHeight)
            }
        }
    }

    private func taskContent(_ presentation: TaskPresentation) -> some View {
        let state = store.rowState(of: live)
        let detail = presentation.detail
        let metadata = [detail.taskTitle, detail.repository, detail.harness].compactMap(\.self).joined(separator: " · ")
        let caption = Text(verbatim: metadata)
        let details = detail.branch.map { branch in
            let separator = metadata.isEmpty ? "" : " · "
            return Text("\(caption)\(separator)\(Text(verbatim: branch).monospaced().foregroundStyle(.tertiary))")
        } ?? caption
        return VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: Self.columnSpacing) {
                view(for: .status, state: state, in: .title)
                titleContent
                if let handoff { handoffButton(handoff) }
                Spacer(minLength: 0)
                if isVisible(.flag) { view(for: .flag, state: state, in: .title) }
                view(for: .contextRing, state: state, in: .title)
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

    @ViewBuilder private var titleLines: some View {
        if projectName != nil, layout.title.contains(.repository) {
            ViewThatFits(in: .horizontal) {
                line(in: .title, showsProject: true)
                line(in: .title, showsProject: false)
            }
        } else {
            line(in: .title, showsProject: false)
        }
    }

    private var titleContent: some View {
        HStack(spacing: Self.columnSpacing) {
            RowTitle(title: session.title, isUnread: isUnread, isSecondary: isArchived || isSnoozed, help: issue.map { "Issue \($0.repository)#\(String($0.number))" })
            if let suggestion {
                RowGlyph(symbol: "sparkle", title: suggestion)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue([session.agent.harness.isOptIn ? session.agent.harness.name : nil, isLocked ? "locked, running in another terminal" : nil].compactMap(\.self).joined(separator: ", "))
    }

    private func line(in slot: SessionRowSlot, showsProject: Bool = true) -> some View {
        let state = store.rowState(of: live)
        let elements = layout.elements(in: slot).filter { isVisible($0) && (showsProject || slot != .title || $0 != .repository) }
        return HStack(spacing: 0) {
            ForEach(Array(elements.enumerated()), id: \.offset) { index, element in
                view(for: element, state: state, in: slot)
                    .padding(.leading, index > 0 && element != .space ? Self.columnSpacing : 0)
                    .layoutPriority(element.rowPriority)
            }
            if slot == .title {
                titleTail
            }
        }
        .padding(.leading, layout.reservesStatusColumn && elements.first != .status ? StatusSlot.width + Self.columnSpacing : 0)
    }

    @ViewBuilder private var titleTail: some View {
        if let handoff {
            handoffButton(handoff)
                .padding(.leading, Self.columnSpacing)
        }
        if !layout.contains(.age) {
            if !layout.title.contains(.space) {
                Spacer(minLength: 0)
            }
            trailingActions
                .padding(.leading, Self.columnSpacing)
        }
    }

    private func handoffButton(_ link: HandoffLink) -> some View {
        Button { _ = store.activate(.session(link.sessionID)) } label: {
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

    private func isVisible(_ element: SessionRowElement) -> Bool {
        switch element {
        case .repository: layout.slot(of: .repository) == .title ? projectName != nil : true
        case .branch: session.branch != nil
        case .status, .title, .space, .age, .harness: true
        case .lastActivity: lastActivity != nil
        case .statusText: statusText != nil
        case .pullRequest: pullRequest != nil || (watch != nil && live == nil)
        case .flag: isFlagged || isLocked
        case .contextRing: ringWindow != nil
        }
    }

    @ViewBuilder
    private func view(for element: SessionRowElement, state: RowState?, in slot: SessionRowSlot) -> some View {
        switch element {
        case .status:
            StatusSlot(state: state, isUnread: isUnread, isOpen: isOpen, isControlled: isControlled)

        case .title:
            titleContent

        case .space:
            Spacer(minLength: 0)

        case .repository:
            if slot == .title, let projectName {
                Text(projectName)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(projectName)
            } else {
                caption(URL(filePath: session.checkout).lastPathComponent, style: HierarchicalShapeStyle.secondary, truncation: .middle)
            }

        case .branch:
            if let branch = session.branch { caption(branch, style: HierarchicalShapeStyle.tertiary, truncation: .middle) }

        case .lastActivity:
            if let lastActivity { caption(lastActivity, style: HierarchicalShapeStyle.secondary, truncation: .tail) }

        case .statusText:
            if let statusText { caption(statusText, style: theme.needsYou, truncation: .tail) }

        case .age:
            ageAndActions

        case .pullRequest:
            pullRequestOrWatch(state: state)

        case .flag:
            HStack(spacing: Self.columnSpacing) {
                if isFlagged { RowGlyph(symbol: "flag.fill", title: "Flagged", color: theme.closed) }
                if isLocked {
                    RowGlyph(symbol: "lock.fill", title: "Running in another terminal")
                        .accessibilityHidden(true)
                }
            }

        case .contextRing:
            if let context, let window = ringWindow { ContextRing(context: context, window: window) }

        case .harness:
            Image(session.agent.harness.asset)
                .resizable()
                .scaledToFit()
                .frame(width: 12, height: 12)
                .help(session.agent.harness.name)
                .accessibilityLabel(session.agent.harness.name)
        }
    }

    private func caption(_ text: String, style: some ShapeStyle, truncation: Text.TruncationMode) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(style)
            .lineLimit(1)
            .truncationMode(truncation)
    }

    private var lastActivity: String? {
        if case let .needsInput(reason?) = live?.activity { return reason }
        return session.recap
    }

    private var statusText: String? {
        guard case let .needsInput(reason) = live?.activity else { return nil }

        return reason == "needs input" ? "Input" : "Approval"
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

    private var trailingActions: some View {
        HStack(spacing: 6) { actions }
            .opacity(showsActions ? 1 : 0)
            .allowsHitTesting(showsActions)
            .accessibilityHidden(!showsActions)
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
    @Environment(Store.self) private var store

    var body: some View {
        let states = isExpanded ? [] : memberIDs.compactMap { store.rowState(of: store.liveBySession[$0]) }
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
        .frame(height: SidebarRowLayout.twoLineHeight)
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
    @ObservedObject var terminal: TerminalViewState
    @Environment(\.sessionRowLayout) private var layout
    @Environment(Store.self) private var store

    var body: some View {
        let state = store.rowState(of: live)
        let usesTaskLayout = store.usesTaskRows
        let height = usesTaskLayout ? SidebarRowLayout.twoLineHeight : tab.kind == .shell ? SidebarRowLayout.terminalHeight : SidebarRowLayout.height(for: layout)
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                StatusSlot(state: state, isUnread: false, isOpen: tab.kind != .shell, isTerminal: tab.kind == .shell, isControlled: store.controlledTabs.contains(tab.id))
                RowTitle(title: tab.title(terminalTitle: terminal.title, sessionTitle: nil))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let watch, state == nil {
                    Spacer(minLength: 0)
                    RowGlyph(symbol: "eye", title: watch.title)
                }
            }
            .frame(height: usesTaskLayout ? SidebarRowLayout.titleLineHeight : height)
            if usesTaskLayout {
                Text(verbatim: URL(filePath: tab.folder).lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, StatusSlot.width + 6)
                    .frame(height: SidebarRowLayout.extraLineHeight)
            }
        }
        .frame(height: height)
        .accessibilityValue(tab.agent.harness.isOptIn ? tab.agent.harness.name : "")
    }
}

struct ShowMoreRow: View {
    let isExpanded: Bool
    let hiddenCount: Int
    let toggle: () -> Void

    var body: some View {
        Button(isExpanded ? "Show less" : "\(hiddenCount) more", action: toggle)
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.leading, 20)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .listRowSeparator(.hidden)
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

private struct RowGlyph: View {
    let symbol: String
    let title: String
    var color = Color.secondary

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 9))
            .foregroundStyle(color)
            .fixedSize()
            .help(title)
            .accessibilityLabel(title)
    }
}

private struct RowActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
