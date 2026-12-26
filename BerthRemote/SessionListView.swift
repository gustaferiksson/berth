import SwiftUI

struct SessionListView: View {
    @Environment(RemoteClient.self) private var client
    @Environment(UpdateCheck.self) private var updates
    @State private var selection: String? = {
        #if DEBUG
        if RemoteClient.isDemo, RemoteClient.showsDemoList { return UserDefaults.standard.bool(forKey: "snapshotDemoOpen") ? "demo" : nil }
        #endif
        return UserDefaults.standard.string(forKey: "remoteSession")
    }()

    @State private var columnVisibility: NavigationSplitViewVisibility = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "snapshotRegularWidth") { return .all }
        #endif
        return .automatic
    }()

    @FocusState private var isSearching: Bool

    @State private var isStartingSession = false
    @State private var query = UserDefaults.standard.string(forKey: "snapshotQuery") ?? ""
    @State private var status = SessionStatusFilter.allCases.first { UserDefaults.standard.string(forKey: "snapshotFilter") == "\($0)" } ?? .all
    @State private var expandedGroups: [String: Bool] = [:]
    @State private var groupsShowingAll: Set<String> = []
    @State private var isShowingSettings = UserDefaults.standard.bool(forKey: "snapshotSettings")
    @State private var isShowingUsage = UserDefaults.standard.bool(forKey: "snapshotUsageSheet")
    @State private var feedback = ActionFeedback(count: 0, action: nil)
    @State private var keyboard = KeyboardTarget<SessionListCommand>()

    var body: some View {
        let pinned = Set(client.groups.first { $0.id == "pinned" }?.sessions.map(\.id) ?? [])
        let groups = visibleGroups
        let searchedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchesTranscripts = client.features.contains(RemoteSearchFeature.name) && searchedQuery.count >= RemoteSearchFeature.minimumQueryLength

        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selection) {
                if let version = updates.available, !isFiltering {
                    Section {
                        Link(destination: UpdateCheck.installURL) {
                            Label("Install Berth Remote \(version)", systemImage: "arrow.down.circle")
                        }
                    }
                }
                if !isFiltering, !client.usageGroups(at: .now).isEmpty {
                    Section {
                        UsageCard { isShowingUsage = true }
                    }
                }
                ForEach(groups) { group in
                    let isCollapsed = group.isCollapsed ?? (group.id == "recent:older")
                    let expansion = if !isFiltering {
                        Binding { expandedGroups[group.id, default: !isCollapsed] } set: { expandedGroups[group.id] = $0 }
                    } else {
                        Binding.constant(true)
                    }
                    let count = group.sessions.count
                    let limit = !isFiltering ? max(0, group.visibleCount ?? count) : count
                    let hiddenCount = max(0, count - limit)
                    let showsAll = groupsShowingAll.contains(group.id)
                    Section {
                        if expansion.wrappedValue {
                            ForEach(listedSessions(in: group)) { session in
                                SessionRow(session: session, groupID: group.id, isChild: isChild(session, in: group), isPinned: session.isPinned ?? pinned.contains(session.id)) {
                                    selection = session.id
                                } didAct: { action in
                                    feedback = ActionFeedback(count: feedback.count + 1, action: action)
                                }
                            }
                            if hiddenCount > 0 {
                                Button {
                                    withAnimation(.smooth(duration: 0.2)) {
                                        if showsAll {
                                            groupsShowingAll.remove(group.id)
                                        } else {
                                            groupsShowingAll.insert(group.id)
                                        }
                                    }
                                } label: {
                                    Text(showsAll ? "Show Less" : "Show More (\(hiddenCount))")
                                        .font(.subheadline)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(.rect)
                                        .hoverEffect()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        if !isFiltering {
                            SessionSectionHeader(title: group.title, count: count, isExpanded: expansion)
                        } else {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.secondary)
                                .textCase(nil)
                        }
                    }
                }
                if searchesTranscripts {
                    TranscriptSearchSection(query: searchedQuery) { hit in
                        client.searchJump = hit.snippets.first.map { (hit.id, $0) }
                        selection = hit.id
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .sensoryFeedback(trigger: feedback) { _, new in
                new.action == .archive ? .warning : .impact(weight: .light)
            }
            .overlay {
                if client.groups.isEmpty, client.state != .connected {
                    ContentUnavailableView("Reconnecting", systemImage: "wifi.slash", description: Text("Berth Remote reconnects when your Mac is reachable."))
                } else if client.groups.isEmpty {
                    ContentUnavailableView("No Sessions", systemImage: "text.bubble", description: Text("Start a session with the + button."))
                } else if groups.isEmpty, !searchesTranscripts {
                    ContentUnavailableView.search
                }
            }
            .searchable(text: $query, prompt: "Search Sessions")
            .searchFocused($isSearching)
            .refreshable { await client.refresh() }
            .safeAreaInset(edge: .bottom) { ConnectionStatus() }
            .navigationTitle("Sessions")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Filter", systemImage: status == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        Picker("Filter", selection: $status) {
                            ForEach(SessionStatusFilter.allCases) { filter in
                                if filter != .flagged || client.features.contains(RemoteTriageFeature.name) {
                                    Label(filter.title, systemImage: filter.symbol).tag(filter)
                                }
                            }
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Session", systemImage: "plus") { isStartingSession = true }
                        .disabled(client.folders.isEmpty || client.state != .connected)
                }
            }
            .sheet(isPresented: $isStartingSession) {
                NewSessionView()
            }
            .sheet(isPresented: $isShowingUsage) {
                UsageSheet()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .alert("Berth", isPresented: Binding { client.notice != nil && selection == nil && !isStartingSession } set: { if !$0 { client.notice = nil } }) {
                Button("OK") {}
            } message: {
                Text(client.notice ?? "")
            }
            .onChange(of: selection) {
                UserDefaults.standard.set(selection, forKey: "remoteSession")
            }
            .task {
                #if DEBUG
                isStartingSession = RemoteClient.showsDemoNewSession
                #endif
            }
            .onChange(of: client.openedSessionID, initial: true) {
                guard let id = client.openedSessionID else { return }

                client.openedSessionID = nil
                selection = id
            }
        } detail: {
            if let selection {
                SessionView(sessionID: selection)
                    .id(selection)
            } else {
                ContentUnavailableView("No Session Selected", systemImage: "text.bubble", description: Text("Choose a session from the sidebar."))
            }
        }
        .focusedSceneValue(keyboard)
        .onChange(of: !client.folders.isEmpty && client.state == .connected, initial: true) { _, canStartSession in
            keyboard.available = canStartSession ? [.newSession] : []
        }
        .onChange(of: keyboard.pressed) { _, command in
            guard let command else { return }

            keyboard.pressed = nil
            switch command {
            case .newSession: isStartingSession = true

            case .search:
                columnVisibility = .all
                isSearching = true

            case .refresh: Task { await client.refresh() }

            case .selectPrevious: moveSelection(by: -1)

            case .selectNext: moveSelection(by: 1)
            }
        }
    }

    private func listedSessions(in group: RemoteGroup) -> [RemoteSession] {
        let isCollapsed = group.isCollapsed ?? (group.id == "recent:older")
        guard isFiltering || expandedGroups[group.id, default: !isCollapsed] else { return [] }

        let count = group.sessions.count
        let limit = !isFiltering ? max(0, group.visibleCount ?? count) : count
        let nested = group.sessions.filter { !isChild($0, in: group) }.flatMap { root in
            [root] + group.sessions.filter { $0.parentID == root.id && isChild($0, in: group) }
        }
        return Array(nested.prefix(groupsShowingAll.contains(group.id) ? count : limit))
    }

    private func isChild(_ session: RemoteSession, in group: RemoteGroup) -> Bool {
        guard let parent = group.sessions.first(where: { $0.id == session.parentID }) else { return false }

        return !group.sessions.contains { $0.id == parent.parentID }
    }

    private func moveSelection(by offset: Int) {
        let ids = visibleGroups.flatMap { listedSessions(in: $0).map(\.id) }
        guard !ids.isEmpty else { return }

        let current = selection.flatMap { ids.firstIndex(of: $0) }
        let target = current.map { min(max($0 + offset, 0), ids.count - 1) } ?? (offset > 0 ? 0 : ids.count - 1)
        selection = ids[target]
    }

    private var isFiltering: Bool { !query.isEmpty || status != .all }

    private var visibleGroups: [RemoteGroup] {
        guard isFiltering else { return client.groups.filter { !$0.sessions.isEmpty } }

        let hiddenGroupIDs = status == .all ? [] : [RemoteTriageFeature.snoozedGroupID, RemoteTriageFeature.doneGroupID]
        let matches = { (session: RemoteSession) in
            status.matches(session) && (query.isEmpty || [session.title, session.folder, session.branch ?? ""].contains { $0.localizedStandardContains(query) })
        }
        return client.groups.compactMap { group in
            guard !hiddenGroupIDs.contains(group.id) else { return nil }

            let sessions = group.sessions.filter(matches)
            guard !sessions.isEmpty else { return nil }

            return RemoteGroup(id: group.id, title: group.title, sessions: sessions, isCollapsed: group.isCollapsed, visibleCount: group.visibleCount)
        }
    }
}

private enum SessionStatusFilter: CaseIterable, Identifiable {
    case all, needsYou, working, unread, flagged

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .needsYou: "Needs You"
        case .working: "Working"
        case .unread: "Unread"
        case .flagged: "Flagged"
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray"
        case .needsYou: "exclamationmark.circle"
        case .working: "ellipsis.circle"
        case .unread: "circlebadge"
        case .flagged: "flag"
        }
    }

    func matches(_ session: RemoteSession) -> Bool {
        switch self {
        case .all: true
        case .needsYou: session.status == "waiting" || session.turnError != nil
        case .working: session.status == "busy"
        case .unread: session.isUnread == true
        case .flagged: session.isFlagged == true
        }
    }
}

private struct SessionSectionHeader: View {
    let title: String
    let count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 0)
                if !isExpanded {
                    Text(count, format: .number)
                }
                Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .contentShape(.rect)
            .hoverEffect()
        }
        .buttonStyle(.plain)
        .textCase(nil)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(isExpanded ? Text(title) : Text("\(title), ^[\(count) session](inflect: true)"))
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
    }
}

private struct ActionFeedback: Equatable {
    let count: Int
    let action: RemoteSessionAction?
}

struct ConnectionStatus: View {
    private static let delay = Duration.seconds(2)

    @Environment(RemoteClient.self) private var client
    @State private var isDown = false

    var body: some View {
        ZStack {
            if isDown {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Reconnecting")
                    Button("Retry") { client.retryNow() }
                        .fontWeight(.semibold)
                }
                .font(.footnote)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: isDown)
        .task(id: client.state == .reconnecting) {
            guard client.state == .reconnecting else {
                isDown = false
                return
            }

            try? await Task.sleep(for: Self.delay)
            guard !Task.isCancelled else { return }

            isDown = true
            AccessibilityNotification.Announcement("Reconnecting").post()
        }
    }
}

private struct SessionRow: View {
    let session: RemoteSession
    let groupID: String
    let isChild: Bool
    let isPinned: Bool
    let open: () -> Void
    let didAct: (RemoteSessionAction) -> Void

    @Environment(RemoteClient.self) private var client
    @State private var isShowingPullRequest = false

    var body: some View {
        let toggleRead = session.isUnread == true ? RemoteSessionAction.markRead : .markUnread
        let toggleRule = isPinned ? RemoteSessionAction.unpin : .pin
        let agent = (session.agent ?? .legacyClaude).name
        let hasTriage = client.features.contains(RemoteTriageFeature.name)
        let isDone = groupID == RemoteTriageFeature.doneGroupID
        let isSnoozed = groupID == RemoteTriageFeature.snoozedGroupID
        let toggleFlag = session.isFlagged == true ? RemoteSessionAction.unflag : .flag

        Button(action: open) {
            SessionRowLabel(session: session, isChild: isChild)
                .contentShape(.rect)
                .hoverEffect()
        }
        .buttonStyle(.plain)
        .listRowInsets(.vertical, 0)
        .accessibilityValue(session.isOpen ? Text("\(agent), Open on Mac") : Text(agent))
        .accessibilityHint("Opens the session")
        .swipeActions(edge: .leading) {
            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { perform(toggleRule) }
                .tint(.yellow)
            if hasTriage {
                Button(session.isFlagged == true ? "Unflag" : "Flag", systemImage: session.isFlagged == true ? "flag.slash" : "flag") { perform(toggleFlag) }
                    .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing) {
            if isDone, hasTriage {
                Button("Mark as Not Done", systemImage: "arrow.uturn.backward") { perform(.unarchive) }
                    .tint(.green)
            } else if session.status == nil {
                Button("Mark as Done", systemImage: "checkmark") { perform(.archive) }
                    .tint(.green)
            }
            Button(session.isUnread == true ? "Mark as Read" : "Mark as Unread", systemImage: session.isUnread == true ? "envelope.open" : "envelope.badge") { perform(toggleRead) }
                .tint(.blue)
        }
        .sheet(isPresented: $isShowingPullRequest) {
            PullRequestSheet(sessionID: session.id)
        }
        .contextMenu {
            Button("Open on Mac", systemImage: "macbook") { perform(.show) }
            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { perform(toggleRule) }
            Button(session.isUnread == true ? "Mark as Read" : "Mark as Unread", systemImage: session.isUnread == true ? "envelope.open" : "envelope.badge") { perform(toggleRead) }
            if hasTriage {
                Button(session.isFlagged == true ? "Unflag" : "Flag", systemImage: session.isFlagged == true ? "flag.slash" : "flag") { perform(toggleFlag) }
                if isSnoozed {
                    Button("Unsnooze", systemImage: "moon.zzz.fill") { perform(.unsnooze) }
                } else if !isDone {
                    Menu("Snooze", systemImage: "moon.zzz") {
                        Button("1 Hour") { perform(.snoozeOneHour) }
                        Button("Tomorrow") { perform(.snoozeTomorrow) }
                        Button("Until It Needs You") { perform(.snoozeUntilNeedsYou) }
                    }
                }
            }
            if let pullRequest = session.pullRequest, client.features.contains(RemotePullRequestFeature.name) {
                Button { isShowingPullRequest = true } label: { Label("Pull Request #\(String(pullRequest.number))", image: Octicon.pullRequest.assetName()) }
            } else if let pullRequest = session.pullRequest, pullRequest.url.scheme == "https" {
                Link(destination: pullRequest.url) {
                    Label("Open Pull Request #\(String(pullRequest.number))", image: Octicon.pullRequest.assetName())
                }
            }
            if let watch = session.pullRequestWatch {
                Section(watch.title) {
                    Text("Expires \(watch.expiresAt, format: .relative(presentation: .named))")
                }
            }
            if isDone, hasTriage {
                Divider()
                Button("Mark as Not Done", systemImage: "arrow.uturn.backward") { perform(.unarchive) }
            } else if session.status == nil {
                Divider()
                Button("Mark as Done", systemImage: "checkmark", role: .destructive) { perform(.archive) }
            }
        } preview: {
            SessionPreview(session: session)
        }
    }

    private func perform(_ action: RemoteSessionAction) {
        didAct(action)
        client.send(.session(sessionID: session.id, action: action))
    }
}

private struct SessionPreview: View {
    let session: RemoteSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.title)
                .font(.headline)
            Text(session.folder)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let branch = session.branch {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let pullRequest = session.pullRequest {
                PullRequestTag(pullRequest: pullRequest)
            }
        }
        .padding()
        .frame(width: 320, alignment: .leading)
    }
}

private struct SessionRowLabel: View {
    let session: RemoteSession
    let isChild: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var unreadDotSize = 10.0
    @ScaledMetric(relativeTo: .body) private var statusSlotWidth = 16.0
    @ScaledMetric(relativeTo: .body) private var titleLineHeight = 22.0
    @ScaledMetric(relativeTo: .body) private var childIndent = 24.0

    var body: some View {
        let isAccessibility = dynamicTypeSize.isAccessibilitySize
        let repo = Text(verbatim: URL(filePath: session.folder).lastPathComponent).foregroundStyle(.tertiary)
        let location = session.branch.map { Text("\(repo) \(Text(verbatim: $0).foregroundStyle(Color.teal))") } ?? repo
        let subtitle = location
            .font(.subheadline)
            .lineLimit(isAccessibility ? nil : 1)
            .truncationMode(.middle)

        let pullRequest = Group {
            if let watch = session.pullRequestWatch, session.status == "idle" || session.status == nil {
                Image(systemName: "eye")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(watch.title)
            } else if let pullRequest = session.pullRequest {
                PullRequestTag(pullRequest: pullRequest)
            }
        }

        let time = SessionTime(session: session)
            .fixedSize(horizontal: true, vertical: false)

        HStack(alignment: .top, spacing: 6) {
            Color.clear
                .frame(width: statusSlotWidth, height: titleLineHeight)
                .overlay { SessionStatusSlot(session: session, unreadDotSize: unreadDotSize) }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    HStack(spacing: 4) {
                        Text(session.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(isAccessibility ? 2 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                        if session.isFlagged == true {
                            Image(systemName: "flag.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .accessibilityLabel("Flagged")
                        }
                        if session.isLocked {
                            Image(systemName: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Locked")
                        }
                        if let waiting = session.waitingChildren, waiting > 0 {
                            Label(String(waiting), systemImage: "exclamationmark.circle")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.15), in: .capsule)
                                .accessibilityLabel(waiting == 1 ? "1 agent waiting for you" : "\(waiting) agents waiting for you")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !isAccessibility {
                        time
                    }
                }
                if isAccessibility {
                    subtitle
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            time
                            pullRequest
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            time
                            pullRequest
                        }
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        subtitle
                            .frame(maxWidth: .infinity, alignment: .leading)
                        pullRequest
                    }
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .padding(.vertical, 10)
        .padding(.leading, isChild ? childIndent : 0)
        .opacity(session.isLocked ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }
}

private struct SessionStatusSlot: View {
    let session: RemoteSession
    let unreadDotSize: Double

    var body: some View {
        Group {
            if session.status == "waiting" {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Needs you")
            } else if let turnError = session.turnError {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Stopped with an error")
                    .accessibilityValue(turnError)
            } else if session.status == "busy" {
                SessionWorkingDots(isCompacting: session.isCompacting == true)
            } else if session.status == "shell" {
                Image(systemName: "terminal")
                    .foregroundStyle(.pink)
                    .accessibilityLabel("Background task running")
            } else if session.isUnread == true {
                Circle()
                    .fill(Color.blue)
                    .frame(width: unreadDotSize, height: unreadDotSize)
                    .accessibilityLabel("Unread")
            }
        }
        .font(.caption2)
    }
}

private struct SessionWorkingDots: View {
    let isCompacting: Bool
    @ScaledMetric(relativeTo: .body) private var dotSize = 4.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset = Double.random(in: 0..<1.2)

    var body: some View {
        Group {
            if reduceMotion {
                dots(phase: 1)
            } else {
                TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: offset), by: 0.4)) { context in
                    dots(phase: Int(((context.date.timeIntervalSinceReferenceDate - offset) / 0.4).rounded()) % 3)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCompacting ? "Compacting" : "Working")
    }

    private func dots(phase: Int) -> some View {
        HStack(spacing: 1) {
            ForEach(0..<3) { index in
                Circle()
                    .fill((isCompacting ? Color.blue : Color.green).opacity(index == phase ? 1 : 0.35))
                    .frame(width: dotSize, height: dotSize)
            }
        }
    }
}

private struct PullRequestTag: View {
    let pullRequest: RemotePullRequest

    @ScaledMetric(relativeTo: .caption) private var iconSize = 12.0
    @ScaledMetric(relativeTo: .caption) private var checkDotSize = 5.0

    var body: some View {
        let tint: Color = switch pullRequest.state {
        case "Open": .green
        case "Merged": .purple
        case "Closed": .red
        default: .secondary
        }
        let checks = ["Open", "Draft"].contains(pullRequest.state) ? pullRequest.checks : nil

        HStack(spacing: 4) {
            OcticonImage(Octicon(pullRequestState: pullRequest.state), size: iconSize)
                .imageScale(.small)
                .foregroundStyle(tint)
            Text(verbatim: "#\(pullRequest.number)")
            if let checks {
                Group {
                    if checks == "passed" || checks == "failed" {
                        Image(systemName: checks == "passed" ? "checkmark" : "xmark")
                            .imageScale(.small)
                            .fontWeight(.semibold)
                            .accessibilityHidden(true)
                    } else {
                        Circle()
                            .frame(width: checkDotSize, height: checkDotSize)
                    }
                }
                .foregroundStyle(ChecksStyle.color(checks))
            }
        }
        .font(.caption)
        .foregroundStyle(Color.secondary)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pull request \(String(pullRequest.number)), \(pullRequest.state)\(checks.map { ", " + ChecksStyle.title($0) } ?? "")")
    }
}

private struct SessionTime: View {
    let session: RemoteSession

    var body: some View {
        Group {
            if session.status == "busy" {
                let since = session.turnStartedAt ?? session.lastPrompt ?? session.lastActivity
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = Duration.seconds(max(0, context.date.timeIntervalSince(since)).rounded(.down))
                    Text(elapsed.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1)))
                }
            } else {
                TimelineView(.everyMinute) { context in
                    Text(age(at: context.date))
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.secondary)
    }

    private func age(at now: Date) -> String {
        let shown = session.lastPrompt ?? session.lastActivity
        let seconds = now.timeIntervalSince(shown)
        if seconds < 60 { return "Now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 6 * 3600 || Calendar.current.isDateInToday(shown) { return "\(Int(seconds / 3600))h" }
        if Calendar.current.isDateInYesterday(shown) { return "Yesterday" }
        if seconds < 6 * 86_400 { return shown.formatted(.dateTime.weekday(.wide)) }
        return shown.formatted(.dateTime.day().month(.abbreviated))
    }
}

private struct NewSessionView: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var prompt = ""
    @State private var agentID: String?
    @State private var modelChoice: [String: String] = [:]
    @State private var effortChoice: [String: String] = [:]
    @State private var usesWorktree = false
    @State private var scope = Scope.folder

    private enum Scope: String, CaseIterable {
        case folder = "Folder"
        case pullRequests = "Pull Requests"
        case issues = "Issues"
    }

    private var offersInbox: Bool {
        client.features.contains(RemoteInbox.feature)
    }

    private var agent: RemoteLaunchAgent? {
        guard let options = client.launchOptions else { return nil }

        return options.agents.first { $0.id == agentID } ?? options.agents.first { $0.id == options.defaultAgent } ?? options.agents.first
    }

    private var model: String {
        guard let agent else { return "" }

        return modelChoice[agent.id] ?? agent.defaultModel ?? ""
    }

    private var efforts: [String] {
        guard let models = agent?.models else { return [] }

        return models.first { $0.slug == model }?.efforts ?? models.flatMap(\.efforts).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    private var effort: String {
        guard let agent, let chosen = effortChoice[agent.id] ?? agent.defaultEffort, efforts.contains(chosen) else { return "" }

        return chosen
    }

    private var offersWorktree: Bool {
        agent?.worktreeFolders.contains(folder) == true
    }

    var body: some View {
        NavigationStack {
            Group {
                if scope == .folder {
                    sessionForm
                } else {
                    if client.features.contains(RemoteItemFeature.name) {
                        ItemBrowser(kind: scope == .issues ? .issue : .pullRequest)
                            .id(scope)
                    } else {
                        InboxList(kind: scope == .issues ? .issue : .pullRequest, dismiss: dismiss)
                    }
                }
            }
            .safeAreaBar(edge: .top) {
                if offersInbox {
                    Picker("Start from", selection: $scope) {
                        ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
            .navigationTitle("New Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                if scope == .folder {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Start", action: start)
                            .disabled(folder.isEmpty)
                    }
                }
            }
            .onAppear {
                if folder.isEmpty { folder = client.folders.first ?? "" }
                client.loadLaunchOptions()
                client.loadInbox()
                #if DEBUG
                if RemoteClient.demoNewSessionScope == "pullRequests" { scope = .pullRequests }
                if RemoteClient.demoNewSessionScope == "issues" { scope = .issues }
                #endif
            }
            .onChange(of: client.launchOptions, initial: true) {
                usesWorktree = client.launchOptions?.startsInWorktree ?? false
            }
        }
    }

    private var sessionForm: some View {
        Form {
            if let options = client.launchOptions, options.agents.count > 1 {
                Section {
                    Picker("Agent", selection: Binding(get: { agent?.id ?? "" }, set: { agentID = $0 })) {
                        ForEach(options.agents) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } header: {
                    Text("Agent")
                }
            }
            if let agent, let models = agent.models, !models.isEmpty {
                Section {
                    Picker("Model", selection: Binding(get: { model }, set: { modelChoice[agent.id] = $0 })) {
                        Text("Default").tag("")
                        ForEach(models) { Text($0.title).tag($0.slug) }
                    }
                    if !efforts.isEmpty {
                        Picker("Effort", selection: Binding(get: { effort }, set: { effortChoice[agent.id] = $0 })) {
                            Text("Default").tag("")
                            ForEach(efforts, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                } footer: {
                    Text("Starts from the defaults set on your Mac. Changes apply to this session only.")
                }
            }
            Picker("Folder", selection: $folder) {
                ForEach(client.folders, id: \.self) { folder in
                    VStack(alignment: .leading) {
                        Text(URL(filePath: folder).lastPathComponent)
                        Text(folder)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .monospaced()
                    .tag(folder)
                }
            }
            .pickerStyle(.navigationLink)
            if offersWorktree {
                Section {
                    Toggle("Worktree", isOn: $usesWorktree)
                } footer: {
                    Text("A worktree gets its own branch. Turn it off to work in the main checkout.")
                }
            }
            TextField("What should \(agent?.name ?? "Claude") do?", text: $prompt, axis: .vertical)
                .lineLimit(3...8)
        }
    }

    private func start() {
        guard let agent else {
            client.send(.newSession(folder: folder, prompt: prompt))
            return dismiss()
        }

        let checkout: RemoteCheckout? = offersWorktree ? (usesWorktree ? .worktree : .main) : nil
        client.send(.startSession(RemoteSessionStart(folder: folder, prompt: prompt, agent: agent.id, checkout: checkout, model: model.isEmpty ? nil : model, effort: effort.isEmpty ? nil : effort)))
        dismiss()
    }
}

private struct InboxList: View {
    @Environment(RemoteClient.self) private var client
    let kind: RemoteInboxItem.Kind
    let dismiss: DismissAction

    private var items: [RemoteInboxItem]? {
        kind == .pullRequest ? client.inbox?.pullRequests : client.inbox?.issues
    }

    private var groups: [(title: String, items: [RemoteInboxItem])] {
        (items ?? []).reduce(into: []) { groups, item in
            if let index = groups.firstIndex(where: { $0.title == item.group }) {
                groups[index].items.append(item)
            } else {
                groups.append((item.group, [item]))
            }
        }
    }

    var body: some View {
        if client.inbox == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items == nil {
            ContentUnavailableView(kind == .pullRequest ? "Couldn’t List Pull Requests" : "Couldn’t List Issues", systemImage: "exclamationmark.circle", description: Text("Your Mac couldn’t reach GitHub with the GitHub CLI (gh)."))
        } else if groups.isEmpty {
            ContentUnavailableView(kind == .pullRequest ? "No Pull Requests" : "No Issues", systemImage: kind == .pullRequest ? "arrow.triangle.pull" : "circle.dotted")
        } else {
            List {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.items) { item in
                            Button { start(item) } label: { row(item) }
                                .buttonStyle(.plain)
                                .disabled(!item.isOpenable)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func row(_ item: RemoteInboxItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title)
                .foregroundStyle(.primary)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text("\(item.repository) #\(String(item.number))")
                if let author = item.author { Text("by \(author)") }
                if item.isDraft == true { Text("Draft") }
                if let checks = item.checks {
                    Image(systemName: ChecksStyle.symbol(checks))
                        .foregroundStyle(ChecksStyle.color(checks))
                        .accessibilityLabel(ChecksStyle.title(checks))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if !item.isOpenable {
                Text("No local checkout of \(item.repository)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func start(_ item: RemoteInboxItem) {
        client.send(.startItem(kind: item.kind, repository: item.repository, number: item.number))
        dismiss()
    }
}
