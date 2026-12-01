import BerthCore
import GhosttyTerminal
import SwiftUI

extension EnvironmentValues {
    @Entry var showsRowActions = false
    @Entry var sessionRowLayout = SessionRowLayout.standard
}

extension SessionRowElement {
    var isText: Bool { [.repository, .branch, .lastActivity, .statusText].contains(self) }
}

enum SidebarRowLayout {
    static let horizontalInset = 16.0
    static let titleLineHeight = 16.0
    static let extraLineHeight = 14.0
    static let verticalPadding = 6.0

    static func height(for layout: SessionRowLayout) -> Double {
        titleLineHeight + extraLineHeight * Double(layout.extraLineCount) + verticalPadding * 2
    }
}

struct SessionRow: View {
    let session: SessionSummary
    let projectName: String?
    let live: LiveSession?
    let watch: PullRequestWatch?
    let isOpen: Bool
    let isLocked: Bool
    let hasBackgroundShell: Bool
    let isUnread: Bool
    let isFlagged: Bool
    let context: SessionContext?
    let pullRequest: PullRequest?
    let morePullRequests: Int
    let suggestion: String?
    let issue: IssueRef?
    let isArchived: Bool
    let isSnoozed: Bool
    let handoff: HandoffLink?
    @Binding var showsLockedNotice: Bool
    @Environment(\.sessionRowLayout) private var layout
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.showsRowActions) private var showsActions
    private static let columnSpacing = 6.0

    var body: some View {
        content
            .frame(height: SidebarRowLayout.height(for: layout))
            .popover(isPresented: $showsLockedNotice, arrowEdge: .trailing) {
                Text("“\(session.title)” is running in another terminal. Quit it there to open it here, so the transcript isn’t written by two processes.")
                    .font(.callout)
                    .frame(width: 280)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !layout.above.isEmpty { extraLine(in: .above) }
            titleLines
                .frame(height: SidebarRowLayout.titleLineHeight)
            if !layout.below.isEmpty { extraLine(in: .below) }
        }
    }

    @ViewBuilder private var titleLines: some View {
        if projectName != nil, layout.title.contains(.repository) {
            ViewThatFits(in: .horizontal) {
                titleLine(showsProject: true)
                titleLine(showsProject: false)
            }
        } else {
            titleLine(showsProject: false)
        }
    }

    private func titleLine(showsProject: Bool) -> some View {
        let state = RowState(live: live)
        return HStack(spacing: Self.columnSpacing) {
            HStack(spacing: Self.columnSpacing) {
                StatusSlot(state: state, isUnread: isUnread, isOpen: isOpen, hasBackgroundShell: hasBackgroundShell)
                RowTitle(title: session.title, isUnread: isUnread, isSecondary: isArchived || isSnoozed, help: issue.map { "Issue \($0.repository)#\(String($0.number))" })
                    .layoutPriority(1)
                if let suggestion {
                    RowGlyph(symbol: "sparkle", title: suggestion)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue([session.agent.harness.isOptIn ? session.agent.harness.name : nil, isLocked ? "locked, running in another terminal" : nil].compactMap(\.self).joined(separator: ", "))
            .layoutPriority(1)
            ForEach(layout.title.filter { isVisible($0) && (showsProject || $0 != .repository) }, id: \.self) { element in
                view(for: element, state: state, in: .title)
            }
            if let handoff {
                handoffButton(handoff)
            }
            if !layout.contains(.age) {
                trailingActions
            }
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

    private func extraLine(in slot: SessionRowSlot) -> some View {
        let state = RowState(live: live)
        let elements = layout.elements(in: slot).filter(isVisible)
        return HStack(spacing: Self.columnSpacing) {
            ForEach(Array(elements.enumerated()), id: \.element) { index, element in
                let endsTextRun = element.isText && !(index + 1 < elements.count && elements[index + 1].isText)
                view(for: element, state: state, in: slot)
                    .frame(maxWidth: endsTextRun ? .infinity : nil, alignment: .leading)
            }
        }
        .padding(.leading, StatusSlot.width + Self.columnSpacing)
        .frame(height: SidebarRowLayout.extraLineHeight)
    }

    private func isVisible(_ element: SessionRowElement) -> Bool {
        switch element {
        case .repository: layout.slot(of: .repository) == .title ? projectName != nil : true
        case .branch: session.branch != nil
        case .age, .harness: true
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
        case .repository:
            if slot == .title, let projectName {
                Text(projectName)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(projectName)
            } else {
                caption(URL(filePath: session.checkout).lastPathComponent, style: HierarchicalShapeStyle.secondary, truncation: .middle, priority: 1)
            }

        case .branch:
            if let branch = session.branch { caption(branch, style: HierarchicalShapeStyle.tertiary, truncation: .middle) }

        case .lastActivity:
            if let lastActivity { caption(lastActivity, style: HierarchicalShapeStyle.secondary, truncation: .tail) }

        case .statusText:
            if let statusText { caption(statusText, style: theme.needsYou, truncation: .tail, priority: 1) }

        case .age:
            ageAndActions

        case .pullRequest:
            pullRequestOrWatch(state: state)

        case .flag:
            if isFlagged { RowGlyph(symbol: "flag.fill", title: "Flagged", color: theme.closed) }
            if isLocked {
                RowGlyph(symbol: "lock.fill", title: "Running in another terminal")
                    .accessibilityHidden(true)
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

    private func caption(_ text: String, style: some ShapeStyle, truncation: Text.TruncationMode, priority: Double = 0) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(style)
            .lineLimit(1)
            .truncationMode(truncation)
            .layoutPriority(priority)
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
        } else if let pullRequest {
            let checks = [.open, .draft].contains(pullRequest.state) ? pullRequest.checks : nil
            let label = "Open pull request #\(pullRequest.number), \(pullRequest.state.rawValue)\(checks.map { ", checks \($0.rawValue)" } ?? "")\(morePullRequests > 0 ? ", \(morePullRequests) more on this session" : "")"
            PullRequestTag(pullRequest: pullRequest, more: morePullRequests)
                .fixedSize()
                .accessibilityLabel(label)
                .modifier(ItemPreviewTrigger(reference: ItemReference(url: pullRequest.url), placement: .sidebar, store: store))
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
    let isExpanded: Bool
    let repositories: [String]
    let state: RowState?
    let isUnread: Bool
    @Environment(\.sessionRowLayout) private var layout

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(repositoryLimit: 3, showsIssue: true)
            row(repositoryLimit: 1, showsIssue: true)
            row(repositoryLimit: 0, showsIssue: false)
        }
        .frame(height: SidebarRowLayout.height(for: layout))
        .accessibilityElement(children: .combine)
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
    }

    private func row(repositoryLimit: Int, showsIssue: Bool) -> some View {
        HStack(spacing: 6) {
            StatusSlot(state: nil, isUnread: false, chevron: isExpanded ? "chevron.down" : "chevron.right")
            RowTitle(title: task.title, isUnread: !isExpanded && isUnread)
                .help(task.issue.map { "\(task.title) · Issue \($0.repository)#\(String($0.number))" } ?? task.title)
            if showsIssue, let issue = task.issue {
                chip("#\(issue.number)")
                    .help("Issue \(issue.repository)#\(String(issue.number))")
            }
            ForEach(repositories.prefix(repositoryLimit), id: \.self) { repository in
                chip(repository)
            }
            if repositoryLimit > 0, repositories.count > repositoryLimit {
                chip("+\(repositories.count - repositoryLimit)")
                    .help(repositories.dropFirst(repositoryLimit).joined(separator: ", "))
            }
            Text(task.sessions.count, format: .number)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .help("^[\(task.sessions.count) session](inflect: true)")
                .accessibilityLabel("^[\(task.sessions.count) session](inflect: true)")
            if let newest = task.sessions.first {
                Text(age(since: newest.lastPrompt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if state != nil || isUnread {
                MemberDot(state: state)
                    .scaleEffect(state == .working ? 0.875 : 1)
                    .fixedSize()
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.primary.opacity(0.08), in: .capsule)
            .fixedSize()
    }
}

struct TabRow: View {
    let tab: Tab
    let live: LiveSession?
    var watch: PullRequestWatch?
    @ObservedObject var terminal: TerminalViewState
    @Environment(\.sessionRowLayout) private var layout

    var body: some View {
        let state = RowState(live: live)
        HStack(spacing: 6) {
            StatusSlot(state: state, isUnread: false, isOpen: tab.kind != .shell, isTerminal: tab.kind == .shell)
            RowTitle(title: tab.title(terminalTitle: terminal.title, sessionTitle: nil))
            if let watch, state == nil {
                Spacer(minLength: 0)
                RowGlyph(symbol: "eye", title: watch.title)
            }
        }
        .frame(height: SidebarRowLayout.height(for: layout))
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
            .frame(maxWidth: .infinity, alignment: .leading)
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
