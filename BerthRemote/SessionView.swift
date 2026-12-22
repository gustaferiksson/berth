import os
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

private let scrollLog = Logger(subsystem: "dev.gustaf.berth.remote", category: "transcript-scroll")

private struct ScrollMetrics: Equatable {
    let offset: CGFloat
    let content: CGFloat
    let container: CGFloat
    let bottomInset: CGFloat
}

private struct TranscriptScrollLog: ViewModifier {
    let sessionID: String
    let turnCount: Int
    let lastTurnID: String?
    let lastEntryID: String?
    let queuedCount: Int
    let pendingCount: Int
    let isAtBottom: Bool
    @Binding var position: ScrollPosition

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(offset: geometry.contentOffset.y, content: geometry.contentSize.height, container: geometry.containerSize.height, bottomInset: geometry.contentInsets.bottom)
            } action: { _, metrics in
                if TranscriptScroll.isBlank(turns: turnCount, offset: metrics.offset, content: metrics.content, container: metrics.container, bottomInset: metrics.bottomInset) {
                    scrollLog.notice("blank viewport, snapping to bottom: offset \(Int(metrics.offset)) content \(Int(metrics.content)) container \(Int(metrics.container)) bottomInset \(Int(metrics.bottomInset)) session \(sessionID, privacy: .public) turns \(turnCount) last \(lastTurnID ?? "-", privacy: .public) queued \(queuedCount) pending \(pendingCount)")
                    position.scrollTo(edge: .bottom)
                } else {
                    scrollLog.debug("scroll: offset \(Int(metrics.offset)) content \(Int(metrics.content)) container \(Int(metrics.container)) atBottom \(isAtBottom)")
                }
            }
            .onChange(of: lastEntryID) { scrollLog.notice("last entry \(lastEntryID ?? "-", privacy: .public) turns \(turnCount) atBottom \(isAtBottom)") }
            .onChange(of: queuedCount) { scrollLog.notice("queued \(queuedCount) turns \(turnCount) last \(lastTurnID ?? "-", privacy: .public) atBottom \(isAtBottom)") }
            .onChange(of: pendingCount) { scrollLog.notice("pending \(pendingCount) turns \(turnCount) last \(lastTurnID ?? "-", privacy: .public) atBottom \(isAtBottom)") }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in scrollLog.info("keyboard will show, turns \(turnCount) atBottom \(isAtBottom)") }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in scrollLog.info("keyboard will hide, turns \(turnCount) atBottom \(isAtBottom)") }
    }
}

struct SessionView: View {
    let sessionID: String

    private static let controlsInset: CGFloat = 24
    private static let keyboardInset: CGFloat = 8

    @Environment(RemoteClient.self) private var client
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var earlierAnchor: String?
    @State private var scrollEpoch = 0
    @State private var visibleTranscriptRows: Set<String> = []
    @ScaledMetric(relativeTo: .subheadline) private var scrollButtonHeight: CGFloat = 36
    // swiftlint:disable:next transcript_edge_state - iOS has no column toggles that reflow the transcript
    @State private var isAtBottom = true
    @State private var hasNewMessages = false
    @State private var isKeyboardUp = false
    @State private var isShowingRunning = UserDefaults.standard.bool(forKey: "snapshotRunning")
    @State private var isShowingContext = UserDefaults.standard.bool(forKey: "snapshotContext")
    @State private var isShowingPullRequest = UserDefaults.standard.bool(forKey: "snapshotPullRequest")
    @State private var isShowingChanges = UserDefaults.standard.bool(forKey: "snapshotChanges")

    var body: some View {
        let session = client.groups.lazy.flatMap(\.sessions).first { $0.id == sessionID }
        let agent = session?.agent ?? .legacyClaude
        let entries = client.entries[sessionID]
        let turns = Turn.turns(from: entries ?? [])
        let isBusy = session?.status == "busy" || session?.status == "waiting"
        let isWaitingForApproval = session?.status == "waiting" && session?.waitingFor != "needs input"
        let queued = session?.status == nil ? [] : client.queued[sessionID] ?? []
        let pending = PendingPrompts.unqueued(client.pending[sessionID] ?? [], queued: queued)
        let activity = client.activity[sessionID]
        let headerAction = HeaderAction(pullRequest: session?.pullRequest, context: activity?.context)

        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                LazyVStack(alignment: .leading, spacing: 32) {
                    if client.earlierStart[sessionID] != nil, client.features.contains(RemoteHistoryFeature.name) {
                        ShowEarlierButton(isLoading: client.loadingEarlier.contains(sessionID)) {
                            earlierAnchor = turns.first { $0.prompt != nil }?.id ?? turns.first?.id
                            client.showEarlier(in: sessionID)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    ForEach(turns) { turn in
                        let isLast = turn.id == turns.last?.id
                        let openCall = isLast ? turn.openCall : nil
                        TurnView(
                            sessionID: sessionID,
                            turn: turn,
                            isFinished: !isLast || !isBusy,
                            isWorking: isLast && session?.status == "busy",
                            turnStartedAt: session?.turnStartedAt,
                            liveCall: openCall.flatMap { session?.status == "busy" ? .running($0.id) : isWaitingForApproval ? .waiting($0.id) : nil },
                            openChanges: isLast && client.features.contains(RemoteChangesFeature.name) ? { isShowingChanges = true } : nil
                        )
                        .modifier(TranscriptRowVisibility(id: turn.id, visibleRows: $visibleTranscriptRows, epoch: $scrollEpoch))
                    }
                }
                if !queued.isEmpty || !pending.isEmpty {
                    VStack(alignment: .trailing, spacing: 12) {
                        ForEach(queued.enumerated(), id: \.offset) { _, text in
                            QueuedPrompt(text: text)
                        }
                        ForEach(pending, id: \.sentAt) { prompt in
                            PendingPromptBubble(
                                prompt: prompt,
                                attachments: client.pendingAttachments[sessionID]?[prompt.sentAt] ?? [],
                                canRetry: client.state == .connected,
                                retry: { client.retryPrompt(prompt, in: sessionID) },
                                dismiss: { client.dismissPrompt(prompt, in: sessionID) }
                            )
                        }
                    }
                    .modifier(TranscriptRowVisibility(id: "prompts", visibleRows: $visibleTranscriptRows, epoch: $scrollEpoch))
                }
            }
            .padding()
            .modifier(ConversationStyle())
        }
        .userActivity(SessionHandoff.activityType) { activity in
            activity.isEligibleForHandoff = true
            activity.userInfo = [SessionHandoff.sessionIDKey: sessionID]
            activity.requiredUserInfoKeys = [SessionHandoff.sessionIDKey]
        }
        .modifier(TranscriptScrollLog(sessionID: sessionID, turnCount: turns.count, lastTurnID: turns.last?.id, lastEntryID: entries?.last?.id, queuedCount: queued.count, pendingCount: pending.count, isAtBottom: isAtBottom, position: $position))
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 80 } action: { _, atBottom in
            isAtBottom = atBottom
            if atBottom { hasNewMessages = false }
        }
        #if DEBUG
        .onAppear { SessionTiming.mark("onAppear, \(turns.count) turns") }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in SessionTiming.mark("content height \(Int(height))") }
        #endif
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.bottom } action: { _, _ in
            guard isAtBottom else { return }

            position.scrollTo(edge: .bottom)
        }
        // swiftlint:disable:next rekeyed_subtree - TranscriptBlankRecovery increments scrollEpoch only when SwiftUI's ScrollView renders blank
        .id(scrollEpoch)
        .modifier(TranscriptBlankRecovery(logger: scrollLog, sessionID: sessionID, turnCount: turns.count, lastTurnID: turns.last?.id, queuedCount: queued.count, pendingCount: pending.count, visibleRows: $visibleTranscriptRows, epoch: $scrollEpoch, position: $position))
        .onChange(of: client.loadingEarlier.contains(sessionID)) { wasLoading, isLoading in
            guard wasLoading, !isLoading, let anchor = earlierAnchor else { return }

            earlierAnchor = nil
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                position.scrollTo(id: anchor, anchor: .top)
            }
        }
        .onChange(of: client.transcriptResets[sessionID]) { _, reset in
            guard reset != nil, isAtBottom || !pending.isEmpty || !queued.isEmpty, client.searchJump?.sessionID != sessionID else { return }

            position.scrollTo(edge: .bottom)
        }
        .onChange(of: entries?.last?.id) {
            guard client.searchJump?.sessionID != sessionID else { return }
            guard isAtBottom else {
                hasNewMessages = true
                return
            }

            position.scrollTo(edge: .bottom)
        }
        .onChange(of: queued) { old, new in
            guard isAtBottom || new.count > old.count else { return }

            position.scrollTo(edge: .bottom)
        }
        .onChange(of: pending) { old, new in
            guard isAtBottom || new.count > old.count else { return }

            position.scrollTo(edge: .bottom)
        }
        .overlay {
            if turns.isEmpty, queued.isEmpty, pending.isEmpty {
                if entries == nil {
                    ProgressView()
                } else {
                    ContentUnavailableView("No Messages Yet", systemImage: "text.bubble", description: Text("Messages appear here once \(agent.name) starts."))
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if let tasks = activity?.tasks, !tasks.isEmpty {
                    RunningStrip(tasks: tasks) { isShowingRunning = true }
                }
                ConnectionStatus()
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
                    if !isAtBottom {
                        Button(action: scrollToEnd) {
                            if hasNewMessages {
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
                        .accessibilityLabel(hasNewMessages ? "New messages, scroll to end" : "Scroll to End")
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
                .animation(.smooth(duration: 0.2), value: hasNewMessages)
                .animation(.smooth(duration: 0.2), value: isAtBottom)
                .alignmentGuide(.top) { $0[.bottom] + 10 }
            }
            .padding(.horizontal, isKeyboardUp ? Self.keyboardInset : Self.controlsInset)
            .padding(.bottom, isKeyboardUp ? Self.keyboardInset : Self.controlsInset)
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
        .navigationTitle(session?.title ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .subtitle) {
                HStack(spacing: 6) {
                    if let session {
                        Text(verbatim: URL(filePath: session.folder).lastPathComponent)
                            .foregroundStyle(Color.purple)
                    }
                    if let branch = session?.branch {
                        Text(verbatim: branch)
                            .foregroundStyle(Color.teal)
                    }
                }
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
                            .foregroundStyle(isFailing ? .red : .primary)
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
                if client.features.contains(RemoteChangesFeature.name) {
                    Button("Changes", systemImage: "arrow.triangle.branch") { isShowingChanges = true }
                }
                Menu("Session Actions", systemImage: "ellipsis") {
                    Section {
                        if let pullRequest = session?.pullRequest {
                            Button { openPullRequest(pullRequest) } label: { Label("Pull Request #\(String(pullRequest.number))", image: Octicon.pullRequest.assetName()) }
                        }
                        if activity?.context != nil {
                            Button("Context", systemImage: "chart.pie") { isShowingContext = true }
                        }
                        if let tasks = activity?.tasks, !tasks.isEmpty {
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
                        Button("Open on Mac", systemImage: "macbook", action: openOnMac)
                        Button("Mark as Unread", systemImage: "circle.fill", action: markUnread)
                    }
                }
            }
        }
        .task(id: client.features) { client.loadBrowserTabs(sessionID: sessionID) }
        .task(id: turns.isEmpty) {
            if !turns.isEmpty { client.rendered(sessionID, turns: turns.count) }
            guard let jump = client.searchJump, jump.sessionID == sessionID, !turns.isEmpty else { return }

            client.searchJump = nil
            try? await Task.sleep(for: .milliseconds(150)) // an earlier scrollTo loses to defaultScrollAnchor(.bottom) on first layout
            guard let id = Turn.id(matching: jump.snippet, in: turns) else { return }

            position.scrollTo(id: id, anchor: .top)
        }
        .task {
            client.subscribe(to: sessionID)
            client.send(.session(sessionID: sessionID, action: .markRead))
        }
        .alert("Berth", isPresented: Binding { client.notice != nil } set: { if !$0 { client.notice = nil } }) {
            Button("OK") {}
        } message: {
            Text(client.notice ?? "")
        }
    }

    private func openPullRequest(_ pullRequest: RemotePullRequest) {
        if client.features.contains(RemotePullRequestFeature.name) {
            isShowingPullRequest = true
        } else if pullRequest.url.scheme == "https" {
            openURL(pullRequest.url)
        }
    }

    private func scrollToEnd() {
        withAnimation(.smooth(duration: 0.25)) { position.scrollTo(edge: .bottom) }
    }

    private func openOnMac() {
        client.send(.session(sessionID: sessionID, action: .show))
    }

    private func markUnread() {
        client.send(.session(sessionID: sessionID, action: .markUnread))
    }
}

private struct ShowEarlierButton: View {
    let isLoading: Bool
    let load: () -> Void

    var body: some View {
        Button("Show Earlier", action: load)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(isLoading)
            .overlay { if isLoading { ProgressView() } }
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
