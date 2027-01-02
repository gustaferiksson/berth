import SwiftUI

#if DEBUG
enum SessionTiming {
    nonisolated(unsafe) static var start = ContinuousClock.now

    static func mark(_ label: String) {
        let elapsed = ContinuousClock.now - start
        NSLog("SESSIONTIMING %@ at %.0f ms", label, Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
        Task { @MainActor in
            let later = ContinuousClock.now - start
            NSLog("SESSIONTIMING main thread free after %@ at %.0f ms", label, Double(later.components.seconds) * 1000 + Double(later.components.attoseconds) / 1e15)
        }
    }
}
#endif

struct SessionView: View {
    let sessionID: String

    static let readableWidth: CGFloat = 720
    private static let controlsInset: CGFloat = 24
    private static let keyboardInset: CGFloat = 8

    @Environment(RemoteClient.self) private var client
    @Environment(RemoteMacs.self) private var macs
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var scroller = TranscriptScroller()
    @ScaledMetric(relativeTo: .subheadline) private var scrollButtonHeight: CGFloat = 36
    @State private var isKeyboardUp = false
    @State private var isShowingRunning = UserDefaults.standard.bool(forKey: "snapshotRunning")
    @State private var isShowingContext = UserDefaults.standard.bool(forKey: "snapshotContext")
    @State private var isShowingPullRequest = UserDefaults.standard.bool(forKey: "snapshotPullRequest")
    @State private var isShowingChanges = UserDefaults.standard.bool(forKey: "snapshotChanges")
    @State private var moveTarget: RemoteClient?

    var body: some View {
        let listed = client.groups.lazy.flatMap(\.sessions).first { $0.id == sessionID }
        let project = client.projects.first { $0.sessionID == sessionID }
        let session = listed ?? project?.unlistedSession
        let title = project?.name ?? session?.title ?? "Session"
        let repository = project == nil ? session.map { "\(URL(filePath: $0.folder).lastPathComponent) " } : nil
        let agent = session?.agent ?? .legacyClaude
        let entries = client.entries[sessionID]
        let turns = Turn.turns(from: entries ?? [])
        let isWaitingForApproval = session?.status == "waiting" && session?.waitingFor != WaitingReason.startQuestion
        let queued = session?.status == nil ? [] : client.queued[sessionID] ?? []
        let pending = PendingPrompts.unqueued(client.pending[sessionID] ?? [], queued: queued)
        let activity = client.activity[sessionID]
        let hasChanges = client.features.contains(RemoteChangesFeature.name)
        let hasChangesInMenu = hasChanges && project != nil && horizontalSizeClass == .compact
        let headerAction = HeaderAction(pullRequest: session?.pullRequest, context: activity?.context)
        let rows = rows(turns: turns, session: session, isWaitingForApproval: isWaitingForApproval, queued: queued, pending: pending)

        // swiftlint:disable:next geometry_reader - the composer's safe area feeds the list's insets in the same layout pass
        GeometryReader { geometry in
            TranscriptList(sessionID: sessionID, rows: rows, insets: geometry.safeAreaInsets, scroller: scroller) {
                client.showEarlier(in: sessionID)
            } openChanges: {
                isShowingChanges = true
            }
            .ignoresSafeArea(edges: .vertical)
        }
        .userActivity(SessionHandoff.activityType) { activity in
            activity.isEligibleForHandoff = true
            activity.userInfo = [SessionHandoff.sessionIDKey: sessionID]
            activity.requiredUserInfoKeys = [SessionHandoff.sessionIDKey]
        }
        #if DEBUG
        .onAppear { SessionTiming.mark("onAppear, \(turns.count) turns") }
        #endif
        .onChange(of: client.transcriptResets[sessionID]) { _, reset in
            guard reset != nil, !pending.isEmpty || !queued.isEmpty, client.searchJump?.sessionID != sessionID else { return }

            scroller.scrollToBottom()
        }
        .onChange(of: entries?.last?.id) {
            guard client.searchJump?.sessionID != sessionID, !scroller.isAtBottom else { return }

            scroller.hasNewMessages = true
        }
        .onChange(of: queued) { old, new in
            if new.count > old.count { scroller.scrollToBottom() }
        }
        .onChange(of: pending) { old, new in
            if new.count > old.count { scroller.scrollToBottom() }
        }
        .overlay {
            if turns.isEmpty, queued.isEmpty, pending.isEmpty {
                if entries == nil {
                    ProgressView()
                } else {
                    ContentUnavailableView("No Messages Yet", systemImage: "text.bubble", description: Text(project == nil ? "Messages appear here once \(agent.name) starts." : "Send \(agent.name) a message to start."))
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if let tasks = activity?.tasks, !tasks.isEmpty, verticalSizeClass != .compact || session?.status != "waiting" {
                    RunningStrip(tasks: tasks) { isShowingRunning = true }
                }
                ConnectionStatus(clients: [client])
                SessionControls(
                    session: session,
                    sessionID: sessionID,
                    pendingCall: isWaitingForApproval ? turns.last?.openCall : nil,
                    approval: activity?.approval,
                    context: activity?.context,
                    permissionMode: activity?.permissionMode,
                    permissionModes: activity?.permissionModes,
                    openContext: { isShowingContext = true },
                    isKeyboardUp: isKeyboardUp
                )
            }
            .overlay(alignment: .top) {
                ZStack {
                    if !scroller.isAtBottom {
                        Button(action: scrollToEnd) {
                            if scroller.hasNewMessages {
                                Label("New Messages", systemImage: "arrow.down")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: scrollButtonHeight)
                                    .glassEffect(.regular.interactive(), in: .capsule)
                            } else {
                                Image(systemName: "arrow.down")
                                    .font(.footnote.weight(.semibold))
                                    .frame(width: scrollButtonHeight, height: scrollButtonHeight)
                                    .glassEffect(.regular.interactive(), in: .circle)
                            }
                        }
                        .accessibilityLabel(scroller.hasNewMessages ? "New messages, scroll to end" : "Scroll to End")
                        .buttonStyle(.plain)
                        .background {
                            Button(action: scrollToEnd) {
                                Color.clear
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        }
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
                    }
                }
                .animation(.smooth(duration: 0.2), value: scroller.hasNewMessages)
                .animation(.smooth(duration: 0.2), value: scroller.isAtBottom)
                .alignmentGuide(.top) { $0[.bottom] + 10 }
            }
            .padding(.horizontal, isKeyboardUp ? Self.keyboardInset : Self.controlsInset)
            .padding(.bottom, isKeyboardUp ? Self.keyboardInset : Self.controlsInset)
            .frame(maxWidth: Self.readableWidth)
            .animation(.smooth(duration: 0.25), value: isKeyboardUp)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isKeyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isKeyboardUp = false }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .sheet(isPresented: $isShowingRunning) {
            RunningSheet(sessionID: sessionID)
        }
        .sheet(isPresented: $isShowingContext) {
            if let context = activity?.context {
                ContextSheet(context: context, agentName: agent.name)
            }
        }
        .sheet(isPresented: $isShowingPullRequest) {
            PullRequestSheet(sessionID: sessionID)
        }
        .sheet(isPresented: $isShowingChanges) {
            ChangesSheet(sessionID: sessionID)
        }
        .modifier(MoveConfirmation(sessionID: sessionID, target: $moveTarget))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .subtitle) {
                let repo = Text(verbatim: repository ?? "").foregroundStyle(.tertiary)
                let branch = Text(verbatim: session?.branch ?? "").foregroundStyle(Color(SyntaxPalette.branch))
                let moving = macs.moving[sessionID].map { Text("Moving to \($0.target.mac.name)…") }
                (moving ?? Text("\(repo)\(branch)"))
                    .font(.footnote)
                    .monospaced()
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Group {
                    switch headerAction {
                    case let .pullRequest(pullRequest, isFailing):
                        Button { openPullRequest(pullRequest) } label: {
                            HStack(spacing: 4) {
                                if isFailing {
                                    Image(systemName: "xmark.circle.fill")
                                } else {
                                    OcticonImage(.pullRequest, size: 14)
                                }
                                Text(verbatim: "#\(pullRequest.number)")
                                    .font(.footnote.weight(.medium).monospacedDigit())
                            }
                            .foregroundStyle(isFailing ? .red : pullRequest.state == "Open" ? .green : .primary)
                        }
                        .accessibilityLabel("Pull Request #\(String(pullRequest.number))\(isFailing ? ", checks failed" : "")")
                        .transition(.blurReplace)

                    case let .context(context):
                        Button { isShowingContext = true } label: {
                            HStack(spacing: 4) {
                                ContextRing(context: context)
                                if let fill = context.fill, fill >= 0.8 {
                                    Text(fill, format: .wholePercent)
                                        .font(.footnote.weight(.medium).monospacedDigit())
                                }
                            }
                        }
                        .transition(.blurReplace)

                    case nil:
                        EmptyView()
                    }
                }
                .animation(.smooth(duration: 0.2), value: headerAction?.kind)
                if let project {
                    ProjectTasksButton(questions: project.decisions.count) { isShowingRunning = true }
                }
                if hasChanges, !hasChangesInMenu {
                    Button("Changes", systemImage: "arrow.triangle.branch") { isShowingChanges = true }
                }
                Menu("Session Actions", systemImage: "ellipsis") {
                    Section {
                        if let pullRequest = session?.pullRequest {
                            Button { openPullRequest(pullRequest) } label: { Label("Pull Request #\(String(pullRequest.number))", image: Octicon.pullRequest.assetName()) }
                        }
                        if hasChangesInMenu {
                            Button("Changes", systemImage: "arrow.triangle.branch") { isShowingChanges = true }
                        }
                        if activity?.context != nil {
                            Button("Context", systemImage: "chart.pie") { isShowingContext = true }
                        }
                        if project == nil, let tasks = activity?.tasks, !tasks.isEmpty {
                            Button("Running Tasks", systemImage: "list.bullet.rectangle") { isShowingRunning = true }
                        }
                    }
                    if let tabs = client.browserTabs[sessionID], !tabs.isEmpty {
                        Section("Browser Tabs") {
                            ForEach(tabs) { tab in
                                Button(tab.title.isEmpty ? tab.url : tab.title, systemImage: "globe") { client.signInOnPhone(sessionID: sessionID, tab: tab) }
                            }
                        }
                    }
                    Section {
                        Button("Open on \(macs.clients.count > 1 ? client.mac.name : "Mac")", systemImage: "macbook", action: openOnMac)
                        if project == nil { MoveButtons(sessionID: sessionID, target: $moveTarget) }
                        if session?.question != nil { Button("Dismiss Question", systemImage: "xmark.circle") { client.send(.session(sessionID: sessionID, action: .dismissQuestion)) } }
                        Button("Mark as Unread", systemImage: "circle.fill", action: markUnread)
                    }
                    .disabled(project != nil && listed == nil)
                }
            }
        }
        .environment(\.agentTint, Color(SyntaxPalette.agent(agent.asset)))
        .task(id: turns.isEmpty) {
            if !turns.isEmpty { client.rendered(sessionID, turns: turns.count) }
            guard let jump = client.searchJump, jump.sessionID == sessionID, !turns.isEmpty else { return }

            client.searchJump = nil
            guard let id = Turn.id(matching: jump.snippet, in: turns) else { return }

            scroller.scroll(toTopOf: id)
        }
        .alert("Berth", isPresented: Binding { client.notice != nil } set: { if !$0 { client.notice = nil } }) {
            Button("OK") {}
        } message: {
            Text(client.notice ?? "")
        }
    }

    private func rows(turns: [Turn], session: RemoteSession?, isWaitingForApproval: Bool, queued: [String], pending: [PendingPrompt]) -> [TranscriptRow] {
        let isBusy = session?.status == "busy" || session?.status == "waiting"
        let hasEarlier = client.earlierStart[sessionID] != nil && client.features.contains(RemoteHistoryFeature.name)
        let earlier = hasEarlier ? [TranscriptRow(id: "earlier", content: .earlier(isLoading: client.loadingEarlier.contains(sessionID)))] : []
        let prompts = queued.isEmpty && pending.isEmpty ? [] : [TranscriptRow(id: "prompts", content: .prompts(queued: queued, pending: pending))]

        return earlier + turns.map { turn in
            let isLast = turn.id == turns.last?.id
            let openCall = isLast ? turn.openCall : nil
            return TranscriptRow(id: turn.id, content: .turn(TranscriptTurn(
                turn: turn,
                isFinished: !isLast || !isBusy,
                isWorking: isLast && session?.status == "busy",
                startedAt: isLast ? session?.turnStartedAt : nil,
                liveCall: openCall.flatMap { session?.status == "busy" ? .running($0.id) : isWaitingForApproval ? .waiting($0.id) : nil },
                showsChanges: isLast && client.features.contains(RemoteChangesFeature.name)
            )))
        } + prompts
    }

    private func openPullRequest(_ pullRequest: RemotePullRequest) {
        if client.features.contains(RemotePullRequestFeature.name) {
            isShowingPullRequest = true
        } else if pullRequest.url.scheme == "https" {
            openURL(pullRequest.url)
        }
    }

    private func scrollToEnd() {
        scroller.scrollToBottom(animated: true)
    }

    private func openOnMac() {
        client.send(.session(sessionID: sessionID, action: .show))
    }

    private func markUnread() {
        client.send(.session(sessionID: sessionID, action: .markUnread))
    }
}

private struct ProjectTasksButton: View {
    let questions: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "checklist")
                if questions > 0 {
                    Text(questions, format: .number)
                        .font(.footnote.weight(.medium).monospacedDigit())
                }
            }
            .foregroundStyle(questions > 0 ? Color.orange : .primary)
        }
        .accessibilityLabel(questions > 0 ? "Tasks, needs you" : "Tasks")
    }
}

private enum HeaderAction {
    case pullRequest(RemotePullRequest, isFailing: Bool)
    case context(RemoteContext)

    init?(pullRequest: RemotePullRequest?, context: RemoteContext?) {
        let openPullRequest = pullRequest.flatMap { $0.state == "Merged" || $0.state == "Closed" ? nil : $0 }
        let isFull = (context?.fill ?? 0) >= 0.8
        if let openPullRequest, openPullRequest.checks == "failed" {
            self = .pullRequest(openPullRequest, isFailing: true)
        } else if let context, isFull {
            self = .context(context)
        } else if let openPullRequest {
            self = .pullRequest(openPullRequest, isFailing: false)
        } else if let context {
            self = .context(context)
        } else {
            return nil
        }
    }

    var kind: String {
        switch self {
        case let .pullRequest(_, isFailing): isFailing ? "failing" : "pullRequest"
        case .context: "context"
        }
    }
}
