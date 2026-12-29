import BerthCore
import BerthUI
import SwiftUI

struct ItemSessionsCard: View {
    let page: ItemPage
    @State private var launch = LaunchChoice()
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let preview = page.preview
        let sessions = store.sessions(on: page.reference)
        let folders = folders(excluding: sessions)
        let canStart = store.localCheckout(of: preview.repository) != nil
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Sessions")
                    .font(.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if !sessions.isEmpty {
                    Text(sessions.count, format: .number)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 4)
                if canStart, !sessions.isEmpty || !folders.isEmpty {
                    Button("New Session", systemImage: "plus") { store.startSession(on: preview, launch: launch) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.berth)
                        .controlSize(.small)
                        .help("Start another session on this \(preview.kind == .pullRequest ? "pull request" : "issue")")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            ForEach(sessions) { session in
                ItemSessionRow(session: session)
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
            }
            ForEach(folders, id: \.path) { folder in
                ItemFolderRow(folder: folder, page: page, launch: launch)
                    .transition(.opacity)
            }
            if sessions.isEmpty, folders.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(canStart ? "No session is working on this \(preview.kind == .pullRequest ? "pull request" : "issue") yet." : "Berth has no local clone of \(preview.repository).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if canStart {
                        FlowLayout(spacing: 6, rowSpacing: 6) {
                            Button("Start Session", systemImage: "play.fill") { store.startSession(on: preview, launch: launch) }
                                .buttonStyle(.berth)
                            LaunchChip(choice: $launch, agents: Store.enabledAgents, store: store)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
        .padding(6)
        .background(theme.foreground.opacity(0.04), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.foreground.opacity(0.1)))
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: sessions.map(\.id) + folders.map(\.path))
        .itemPageProbe(.sessionsCard)
        .itemPageProbe("sessions", values: sessions.map(\.id))
        .itemPageProbe("folders", values: folders.map(\.path))
        .task(id: roots) {
            for root in roots where store.reviewWorktrees[root] == nil {
                store.reviewWorktrees[root] = []
                store.reviewWorktrees[root] = await PullRequestCheckout.worktrees(in: root)
            }
        }
    }

    private var heads: [(repository: String, branch: String)] {
        let preview = page.preview
        if preview.kind == .pullRequest { return preview.headRefName.map { [(preview.repository, $0)] } ?? [] }

        let links = store.issueLinks.links(of: IssueRef(repository: preview.repository, number: preview.number)) ?? []
        return links.compactMap { link in store.linkedPullRequests[link]?.headRefName.map { (link.repository, $0) } }
    }

    private var roots: [String] {
        Set(heads.compactMap { store.localCheckout(of: $0.repository) }).sorted()
    }

    private func folders(excluding sessions: [SessionSummary]) -> [WorktreeEntry] {
        let used = Set(sessions.flatMap { [$0.cwd, $0.checkout] })
        return heads.flatMap { head in
            (store.localCheckout(of: head.repository).flatMap { store.reviewWorktrees[$0] } ?? []).filter { $0.branch == head.branch && !used.contains($0.path) }
        }
    }
}

struct ItemSessionRow: View {
    let session: SessionSummary
    @State private var isHovering = false
    @FocusState private var isFocused: Bool
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let tab = store.tab(forSession: session.id)
        let pullRequests = store.pullRequests(of: session)
        let isArchived = store.archivedSessions.contains { $0.id == session.id }
        SessionRow(
            session: session,
            row: store.rowState(of: .session(session.id)),
            watch: nil,
            isOpen: tab != nil,
            isLocked: false,
            isUnread: store.isUnread(session),
            isFlagged: store.flaggedIDs.contains(session.id),
            context: nil,
            pullRequest: pullRequests.first?.pullRequest,
            morePullRequests: max(pullRequests.count - 1, 0),
            isMorePullRequestsAtLeast: false,
            suggestion: nil,
            issue: nil,
            isArchived: isArchived,
            handoff: nil,
            showsLockedNotice: false
        )
        .environment(\.showsRowActions, false)
        .padding(.horizontal, 8)
        .background(theme.foreground.opacity(isFocused ? 0.1 : isHovering ? 0.06 : 0), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .onTapGesture(perform: activate)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            activate()
            return .handled
        }
        .modifier(SessionHoverTrigger(session: session, pullRequests: pullRequests, context: nil, isNoticeShown: false, store: store, position: .right))
        .itemPageProbe(.sessionRow(session.id))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, activate)
        .help(isArchived ? "Done. Click to reopen." : "")
    }

    private func activate() {
        store.activate(.session(session.id))
    }
}

struct ItemFolderRow: View {
    let folder: WorktreeEntry
    let page: ItemPage
    let launch: LaunchChoice
    @State private var isHovering = false
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Button(action: start) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: StatusSlot.width)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(URL(filePath: folder.path).lastPathComponent)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(verbatim: folder.branch ?? "")
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text("Start Session")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .opacity(isHovering ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: SidebarRowLayout.twoLineHeight - 8)
            .background(theme.foreground.opacity(isHovering ? 0.06 : 0), in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help("Worktree with no session yet. Start one in \(MachinePath.unwrapped(folder.path)).")
        .accessibilityLabel("Worktree \(URL(filePath: folder.path).lastPathComponent), no session yet, start a session")
    }

    private func start() {
        let preview = page.preview
        if preview.kind == .pullRequest, let root = store.localCheckout(of: preview.repository) {
            store.openPullRequest(PullRequestLink(repository: preview.repository, number: preview.number), url: preview.url, opening: .worktree(root), launch: launch)
        } else {
            store.openSession(launch.agent, cwd: folder.path, checkout: .main, options: launch.options)
        }
    }
}
