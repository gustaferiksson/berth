import SwiftUI

struct SessionListView: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(UpdateCheck.self) private var updates
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection = restoredSelection
    @State private var compactColumn = restoredSelection == nil ? NavigationSplitViewColumn.sidebar : .detail
    @State private var segment = ListSegment.allCases.first { UserDefaults.standard.string(forKey: "snapshotSegment") == "\($0)" } ?? .sessions
    @State private var item: RemoteListedItem?
    @State private var project: (mac: String, id: UUID)?
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @State private var isListOverlaid: Bool?

    @FocusState private var isSearching: Bool

    @State private var isStartingSession = false
    @State private var isStartingProject = false
    @State private var query = UserDefaults.standard.string(forKey: "snapshotQuery") ?? ""
    @State private var status = SessionStatusFilter.allCases.first { UserDefaults.standard.string(forKey: "snapshotFilter") == "\($0)" } ?? .all
    @State private var expandedGroups: [String: Bool] = [:]
    @State private var groupsShowingAll: Set<String> = []
    @State private var isShowingSettings = UserDefaults.standard.bool(forKey: "snapshotSettings")
    @State private var isShowingUsage = UserDefaults.standard.bool(forKey: "snapshotUsageSheet")
    @State private var feedback = ActionFeedback(count: 0, action: nil)
    @State private var awayMacs: Set<RemoteMac.ID> = []
    @State private var keyboard = KeyboardTarget<SessionListCommand>()

    var body: some View {
        let isPrimaryAway = macs.primary?.state != .connected && macs.clients.contains { $0.state == .connected }
        let offersItems = isPrimaryAway || macs.primary?.features.contains(RemoteItemFeature.name) == true
        let hasDetail = selection != nil || item != nil || project != nil
        let shownSessionID = item == nil ? selection : nil
        let canStartSession = macs.clients.contains(where: \.canStartSession)
        let sessionClient = selection.flatMap(macs.client)
        let notifying = isStartingSession ? nil : macs.clients.first { $0.notice != nil && !(hasDetail && $0 === (item == nil ? sessionClient : macs.primary)) }
        let unreachable = macs.clients.filter { $0.state != .connected }.map(\.mac.id)

        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
            VStack(spacing: 0) {
                if offersItems {
                    Picker("Show", selection: $segment) {
                        ForEach(ListSegment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                if let kind = segment.kind {
                    ItemBrowser(kind: kind, openID: item?.id) { chosen in
                        project = nil
                        item = chosen
                        showDetail()
                    }
                    .id([kind.rawValue, macs.primary?.mac.id])
                    .environment(macs.primary)
                } else {
                    sessionList
                }
            }
            .scrollContentBackground(.hidden)
            .background(sizeClass == .compact ? Color(.systemGroupedBackground) : .clear)
            .navigationBarTitleDisplayMode(.inline)
            .contentMargins(.top, 8, for: .scrollContent)
            .safeAreaInset(edge: .bottom) { ConnectionStatus(clients: macs.clients) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
                ToolbarItem(placement: .primaryAction) {
                    if macs.clients.contains(where: \.canChangeProjects) {
                        Menu("New", systemImage: "plus") {
                            Button("New Session", systemImage: "text.bubble") { isStartingSession = true }
                                .disabled(!canStartSession)
                            Button("New Project", systemImage: "folder") { isStartingProject = true }
                        }
                    } else {
                        Button("New Session", systemImage: "plus") { isStartingSession = true }
                            .disabled(!canStartSession)
                    }
                }
            }
            .sheet(isPresented: $isStartingSession) {
                NewSessionSheet()
            }
            .sheet(isPresented: $isStartingProject) {
                NewProjectSheet { open($0, on: $1) }
            }
            .sheet(isPresented: $isShowingUsage) {
                UsageSheet()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .alert("Berth", isPresented: Binding { notifying != nil } set: { if !$0 { notifying?.notice = nil } }) {
                Button("OK") {}
            } message: {
                Text(notifying?.notice ?? "")
            }
            .onChange(of: shownSessionID) {
                UserDefaults.standard.set(shownSessionID, forKey: "remoteSession")
            }
            .onChange(of: sessionClient?.mac.id) {
                UserDefaults.standard.set(sessionClient?.mac.id, forKey: "remoteSessionMac")
            }
            .onChange(of: compactColumn) {
                guard compactColumn == .sidebar, sizeClass == .compact else { return }

                selection = nil
                project = nil
                item = nil
            }
            .onChange(of: offersItems) {
                if !offersItems { segment = .sessions }
            }
            .task {
                #if DEBUG
                isStartingSession = RemoteClient.showsDemoNewSession
                isStartingProject = RemoteClient.showsDemoNewProject
                #endif
            }
            #if DEBUG
            .onChange(of: macs.primary?.projects.first?.id, initial: true) {
                if RemoteClient.isDemo, UserDefaults.standard.bool(forKey: "snapshotDemoProjectOpen"), let client = macs.primary, let first = client.projects.first { open(first.id, on: client) }
            }
            #endif
            .onChange(of: macs.openedSessionID, initial: true) {
                guard let id = macs.openedSessionID else { return }

                macs.openedSessionID = nil
                open(id)
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 350, max: 400)
        } detail: {
            if let project, let client = macs.clients.first(where: { $0.mac.id == project.mac }) {
                NavigationStack {
                    RemoteProjectView(client: client, id: project.id, open: open) {
                        guard self.project?.id == project.id else { return }

                        self.project = nil
                        columnVisibility = .all
                        compactColumn = .sidebar
                    }
                }
            } else if let item {
                ItemDetailView(repository: item.repository, number: item.number, title: item.title) {
                    segment = .sessions
                    self.item = nil
                    columnVisibility = .all
                    if selection == nil { compactColumn = .sidebar }
                }
                .id([item.id, macs.primary?.mac.id])
                .environment(macs.primary)
            } else if let selection {
                if let sessionClient {
                    SessionView(sessionID: selection)
                        .id([selection, sessionClient.mac.id])
                        .environment(sessionClient)
                } else if unreachable.isEmpty {
                    ContentUnavailableView("Session Not Found", systemImage: "text.bubble", description: Text("None of your Macs list this session."))
                } else {
                    ProgressView()
                }
            } else if segment == .sessions {
                ContentUnavailableView("No Session Selected", systemImage: "text.bubble", description: Text("Choose a session from the sidebar."))
            } else {
                ContentUnavailableView(segment == .issues ? "No Issue Selected" : "No Pull Request Selected", image: (segment == .issues ? Octicon.issueOpened : .pullRequest).assetName(size: 24), description: Text("Choose one from the sidebar."))
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: Bool.self) { [sizeClass] in sizeClass == .regular && $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing < 780 } action: { isListOverlaid = $0 }
        .onChange(of: isListOverlaid) { columnVisibility = isListOverlaid == true && hasDetail ? .detailOnly : .all }
        .onChange(of: [selection, sessionClient?.mac.id], initial: true) {
            for client in macs.clients where selection == nil || sessionClient != nil && client !== sessionClient { client.unsubscribe() }
            guard let selection, let sessionClient else { return }

            sessionClient.subscribe(to: selection)
            sessionClient.send(.session(sessionID: selection, action: .markRead))
            sessionClient.loadBrowserTabs(sessionID: selection)
        }
        .onChange(of: sessionClient?.features) {
            if let selection { sessionClient?.loadBrowserTabs(sessionID: selection) }
        }
        .task(id: unreachable) {
            if !unreachable.isEmpty { try? await Task.sleep(for: ConnectionStatus.delay) }
            if !Task.isCancelled { awayMacs = macs.clients.count > 1 ? Set(unreachable) : [] }
        }
        .focusedSceneValue(keyboard)
        .onChange(of: canStartSession, initial: true) { _, canStartSession in
            keyboard.available = canStartSession ? [.newSession] : []
        }
        .onChange(of: keyboard.pressed) { _, command in
            guard let command else { return }

            keyboard.pressed = nil
            switch command {
            case .newSession: isStartingSession = true

            case .search:
                segment = .sessions
                columnVisibility = .all
                Task { isSearching = true }

            case .refresh: Task { await macs.refresh() }

            case .selectPrevious: moveSelection(by: -1)

            case .selectNext: moveSelection(by: 1)
            }
        }
    }

    private var sessionList: some View {
        let pinned = Set(macs.groups.first { $0.id == "pinned" }?.sessions.map(\.id) ?? [])
        let groups = visibleGroups
        let searchedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let searched = searchedQuery.count >= RemoteSearchFeature.minimumQueryLength ? macs.clients.filter { $0.state == .connected && $0.features.contains(RemoteSearchFeature.name) } : []

        return List {
            if let version = updates.available, !isFiltering {
                Section {
                    Link(destination: UpdateCheck.installURL) {
                        Label("Install Berth Remote \(version)", systemImage: "arrow.down.circle")
                    }
                }
            }
            if !isFiltering, !macs.usageGroups(at: .now).isEmpty {
                Section {
                    UsageCard { isShowingUsage = true }
                }
            }
            if !isFiltering {
                RemoteProjectSection(selected: project) { open($1, on: $0) }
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
                            let client = macs.client(for: session.id)
                            SessionRow(session: session, macName: macs.clients.count > 1 ? client?.mac.name : nil, isAway: client.map { awayMacs.contains($0.mac.id) } ?? false, groupID: group.id, isChild: isChild(session, in: group), isPinned: session.isPinned ?? pinned.contains(session.id), isSelected: item == nil && selection == session.id, cardFill: Color(sizeClass == .compact ? .secondarySystemGroupedBackground : .tertiarySystemFill)) {
                                open(session.id)
                            } didAct: { action in
                                feedback = ActionFeedback(count: feedback.count + 1, action: action)
                            }
                            .environment(client)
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
                            .listRowInsets(.horizontal, SessionRow.inset)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        }
                    }
                } header: {
                    Group {
                        if !isFiltering {
                            SessionSectionHeader(title: group.title, count: count, isExpanded: expansion)
                        } else {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.secondary)
                                .textCase(nil)
                        }
                    }
                    .padding(.horizontal, SessionRow.inset - SessionRow.margin)
                }
                .listSectionMargins(.horizontal, 0)
            }
            ForEach(searched, id: \.mac.id) { client in
                TranscriptSearchSection(query: searchedQuery, macName: macs.clients.count > 1 ? client.mac.name : nil) { hit in
                    (macs.client(for: hit.id) ?? client).searchJump = hit.snippets.first.map { (hit.id, $0) }
                    open(hit.id)
                }
                .environment(client)
            }
        }
        .listStyle(.sidebar)
        .listSectionSpacing(.compact)
        .sensoryFeedback(trigger: feedback) { _, new in
            new.action == .archive ? .warning : .impact(weight: .light)
        }
        .overlay {
            if macs.groups.isEmpty, !macs.clients.contains(where: { $0.state == .connected }) {
                ContentUnavailableView("Reconnecting", systemImage: "wifi.slash", description: Text("Berth Remote reconnects when your Mac is reachable."))
            } else if macs.groups.isEmpty {
                ContentUnavailableView("No Sessions", systemImage: "text.bubble", description: Text("Start a session with the + button."))
            } else if groups.isEmpty, searched.isEmpty {
                ContentUnavailableView.search
            }
        }
        .searchable(text: $query, prompt: "Search Sessions")
        .searchFocused($isSearching)
        .refreshable { await macs.refresh() }
        .navigationTitle("Sessions")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Filter", systemImage: status == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("Filter", selection: $status) {
                        ForEach(SessionStatusFilter.allCases) { filter in
                            if filter != .flagged || macs.clients.contains(where: { $0.features.contains(RemoteTriageFeature.name) }) {
                                Label(filter.title, systemImage: filter.symbol).tag(filter)
                            }
                        }
                    }
                }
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
        guard segment == .sessions, !ids.isEmpty else { return }

        let current = selection.flatMap { ids.firstIndex(of: $0) }
        let target = current.map { min(max($0 + offset, 0), ids.count - 1) } ?? (offset > 0 ? 0 : ids.count - 1)
        open(ids[target])
    }

    private func open(_ sessionID: String) {
        project = nil
        segment = .sessions
        item = nil
        selection = sessionID
        showDetail()
    }

    private func open(_ projectID: UUID, on client: RemoteClient) {
        segment = .sessions
        selection = nil
        item = nil
        project = (client.mac.id, projectID)
        showDetail()
    }

    private func showDetail() {
        compactColumn = .detail
        if isListOverlaid == true { columnVisibility = .detailOnly }
    }

    private static var restoredSelection: String? {
        #if DEBUG
        if RemoteClient.isDemo, RemoteClient.showsDemoList { return UserDefaults.standard.bool(forKey: "snapshotDemoOpen") ? "demo" : nil }
        #endif
        return UserDefaults.standard.string(forKey: "remoteSession")
    }

    private var isFiltering: Bool { !query.isEmpty || status != .all }

    private var visibleGroups: [RemoteGroup] {
        guard isFiltering else { return macs.groups.filter { !$0.sessions.isEmpty } }

        let hiddenGroupIDs = status == .all ? [] : [RemoteTriageFeature.snoozedGroupID, RemoteTriageFeature.doneGroupID]
        let matches = { (session: RemoteSession) in
            status.matches(session) && (query.isEmpty || [session.title, session.folder, session.branch ?? ""].contains { $0.localizedStandardContains(query) })
        }
        return macs.groups.compactMap { group in
            guard !hiddenGroupIDs.contains(group.id) else { return nil }

            let sessions = group.sessions.filter(matches)
            guard !sessions.isEmpty else { return nil }

            return RemoteGroup(id: group.id, title: group.title, sessions: sessions, isCollapsed: group.isCollapsed, visibleCount: group.visibleCount)
        }
    }
}

private enum ListSegment: String, CaseIterable {
    case sessions = "Sessions"
    case issues = "Issues"
    case pullRequests = "PRs"

    var kind: RemoteInboxItem.Kind? {
        switch self {
        case .sessions: nil
        case .issues: .issue
        case .pullRequests: .pullRequest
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
        case .needsYou: session.needsYou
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

    @ScaledMetric(relativeTo: .subheadline) private var chevronWidth = 14.0

    var body: some View {
        Button {
            withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.forward")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: chevronWidth)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(Color.secondary)
                Spacer(minLength: 0)
                if !isExpanded {
                    Text(count, format: .number)
                        .foregroundStyle(Color.secondary)
                }
            }
            .font(.subheadline.weight(.medium))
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
    static let delay = Duration.seconds(2)

    let clients: [RemoteClient]

    @State private var isDown = false

    var body: some View {
        let isReconnecting = clients.allSatisfy { $0.state != .connected }

        ZStack {
            if isDown {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Reconnecting")
                    Button("Retry") { for client in clients { client.retryNow() } }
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
        .task(id: isReconnecting) {
            guard isReconnecting else {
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

struct SessionRow: View {
    static let margin = 16.0
    static let inset = margin + 14

    let session: RemoteSession
    let macName: String?
    let isAway: Bool
    let groupID: String
    let isChild: Bool
    let isPinned: Bool
    let isSelected: Bool
    let cardFill: Color
    let open: () -> Void
    let didAct: (RemoteSessionAction) -> Void

    @Environment(RemoteClient.self) private var client
    @Environment(RemoteMacs.self) private var macs
    @State private var isShowingPullRequest = false
    @State private var moveTarget: RemoteClient?

    var body: some View {
        let toggleRead = session.isUnread == true ? RemoteSessionAction.markRead : .markUnread
        let toggleRule = isPinned ? RemoteSessionAction.unpin : .pin
        let agent = (session.agent ?? .legacyClaude).name
        let hasTriage = client.features.contains(RemoteTriageFeature.name)
        let isDone = groupID == RemoteTriageFeature.doneGroupID
        let canMarkDone = !["busy", "waiting"].contains(session.status)
        let isSnoozed = groupID == RemoteTriageFeature.snoozedGroupID
        let toggleFlag = session.isFlagged == true ? RemoteSessionAction.unflag : .flag
        let isCard = ["active", "recent:active"].contains(groupID)

        Button(action: open) {
            SessionRowLabel(session: session, macName: macName, movingTo: macs.moving[session.id]?.target.mac.name, isAway: isAway, isChild: isChild)
                .contentShape(.rect)
                .hoverEffect()
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: Self.inset, bottom: 0, trailing: Self.inset))
        .listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : isCard ? cardFill : .clear)
                .padding(.vertical, isCard ? 2 : 0)
                .padding(.horizontal, Self.margin)
        )
        .accessibilityValue("\(agent)\(session.isOpen ? ", Open on Mac" : "")\(isAway ? ", Mac not reachable" : "")")
        .accessibilityHint("Opens the session")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
            } else if canMarkDone {
                Button("Mark as Done", systemImage: "checkmark") { perform(.archive) }
                    .tint(.green)
            }
            Button(session.isUnread == true ? "Mark as Read" : "Mark as Unread", systemImage: session.isUnread == true ? "envelope.open" : "envelope.badge") { perform(toggleRead) }
                .tint(.blue)
        }
        .sheet(isPresented: $isShowingPullRequest) {
            PullRequestSheet(sessionID: session.id)
        }
        .modifier(MoveConfirmation(sessionID: session.id, target: $moveTarget))
        .contextMenu {
            Button("Open on \(macName ?? "Mac")", systemImage: "macbook") { perform(.show) }
            MoveButtons(sessionID: session.id, target: $moveTarget)
            if session.question != nil { Button("Dismiss Question", systemImage: "xmark.circle") { perform(.dismissQuestion) } }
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
            } else if canMarkDone {
                Divider()
                Button("Mark as Done", systemImage: "checkmark") { perform(.archive) }
            }
        } preview: {
            SessionPreview(session: session, macName: macName)
        }
    }

    private func perform(_ action: RemoteSessionAction) {
        didAct(action)
        client.send(.session(sessionID: session.id, action: action))
    }
}

private struct SessionPreview: View {
    let session: RemoteSession
    let macName: String?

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
            if let macName {
                Label(macName, systemImage: "desktopcomputer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let pullRequest = session.pullRequest {
                HStack(spacing: 6) {
                    PullRequestGlyph(pullRequest: pullRequest)
                    Text(verbatim: "#\(pullRequest.number)")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .font(.footnote)
            }
        }
        .padding()
        .frame(width: 320, alignment: .leading)
    }
}

private struct SessionRowLabel: View {
    let session: RemoteSession
    let macName: String?
    let movingTo: String?
    let isAway: Bool
    let isChild: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var childIndent = 24.0

    var body: some View {
        let isAccessibility = dynamicTypeSize.isAccessibilitySize
        let repo = Text(verbatim: URL(filePath: session.folder).lastPathComponent).foregroundStyle(.tertiary)
        let delegates = session.waitingChildren.flatMap { $0 > 0 ? Text("^[\($0) delegate](inflect: true) waiting for you").foregroundStyle(Color.orange) : nil }
        let detail = movingTo.map { Text("Moving to \($0)…").foregroundStyle(Color.secondary) }
            ?? session.line.map { Text(verbatim: $0).foregroundStyle(session.needsYou ? Color.orange : Color.secondary) }
            ?? delegates
            ?? session.branch.map { Text(verbatim: $0).foregroundStyle(Color(SyntaxPalette.branch)) }

        HStack(alignment: .top, spacing: 10) {
            SessionMark(session: session)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(session.title)
                        .font(.body.weight(session.isUnread == true ? .semibold : .regular))
                        .foregroundStyle(Color.primary)
                        .lineLimit(isAccessibility ? 2 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !isAccessibility { SessionGlyphs(session: session) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(detail.map { "\(repo)  \($0)" } ?? "\(repo)")
                        .font(.subheadline)
                        .lineLimit(isAccessibility ? 3 : 1)
                        .truncationMode(session.line == nil ? .middle : .tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let macName {
                        Text(macName)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel("On \(macName)")
                    }
                }
                if isAccessibility { SessionGlyphs(session: session) }
            }
        }
        .padding(.vertical, 9)
        .padding(.leading, isChild ? childIndent : 0)
        .opacity(session.isLocked || isAway ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }
}

private struct SessionGlyphs: View {
    let session: RemoteSession

    var body: some View {
        HStack(spacing: 6) {
            if session.isFlagged == true {
                Image(systemName: "flag.fill")
                    .foregroundStyle(.red)
                    .accessibilityLabel("Flagged")
            }
            if session.isLocked {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Locked")
            }
            if let watch = session.pullRequestWatch, session.status == "idle" || session.status == nil {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(watch.title)
            } else if let pullRequest = session.pullRequest {
                PullRequestGlyph(pullRequest: pullRequest)
            }
            AgeText(since: session.lastPrompt ?? session.lastActivity)
        }
        .font(.footnote)
        .fixedSize()
    }
}

private struct SessionMark: View {
    let session: RemoteSession

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var size = 28.0

    var body: some View {
        let agent = session.agent ?? .legacyClaude
        let ring = ring
        let tint = Color(SyntaxPalette.agent(agent.asset))

        Image(agent.asset)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size * 0.5, height: size * 0.5)
            .foregroundStyle(tint.opacity(ring != nil || session.isOpen ? 1 : 0.55))
            .frame(width: size * 0.78, height: size * 0.78)
            .background(tint.opacity(0.1), in: .circle)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .overlay {
                if let ring {
                    Circle()
                        .strokeBorder(ring.color, lineWidth: size / 12)
                        .phaseAnimator(ring.breathes && !reduceMotion ? [1, 0.2] : [1]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 2) }
                        .accessibilityLabel(ring.label)
                        .accessibilityValue(session.turnError ?? "")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if session.needsYou {
                    Image(systemName: session.askedQuestion ? "questionmark.circle.fill" : "exclamationmark.circle.fill")
                        .resizable()
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .orange)
                        .frame(width: size * 0.5, height: size * 0.5)
                        .offset(x: size * 0.12, y: size * 0.12)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if session.isUnread == true {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: size * 0.36, height: size * 0.36)
                        .offset(x: size * 0.08, y: size * -0.08)
                        .accessibilityLabel("Unread")
                }
            }
    }

    private var ring: (color: Color, label: LocalizedStringKey, breathes: Bool)? {
        if session.turnError != nil { return (.orange, "Stopped with an error", false) }
        if session.needsYou { return (.orange, session.askedQuestion ? "Asked a question" : "Needs you", false) }
        if session.isCompacting == true { return (.blue, "Compacting", true) }
        if session.status == "busy" { return (.green, "Working", true) }
        if session.status == "shell" { return (.pink, "Background task running", false) }
        return nil
    }
}

struct PullRequestGlyph: View {
    let pullRequest: RemotePullRequest

    @ScaledMetric(relativeTo: .footnote) private var size = 14.0

    var body: some View {
        let tint: Color = switch pullRequest.state {
        case "Open": .green
        case "Merged": .purple
        case "Closed": .red
        default: .secondary
        }
        let checks = ["Open", "Draft"].contains(pullRequest.state) ? pullRequest.checks : nil

        OcticonImage(Octicon(pullRequestState: pullRequest.state), size: size)
            .foregroundStyle(tint)
            .accessibilityLabel("Pull request \(String(pullRequest.number)), \(pullRequest.state)\(checks.map { ", " + ChecksStyle.title($0) } ?? "")")
    }
}

private extension RemoteSession {
    var needsYou: Bool { status == "waiting" || needsYouReason != nil || (waitingChildren ?? 0) > 0 }
    var askedQuestion: Bool { status != "waiting" && turnError == nil && question != nil }
}

struct AgeText: View {
    let since: Date

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(age(at: context.date))
        }
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    private func age(at now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(since))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86_400 { return "\(seconds / 3600)h" }
        if seconds < 7 * 86_400 { return "\(seconds / 86_400)d" }
        return "\(seconds / (7 * 86_400))w"
    }
}

private struct NewSessionSheet: View {
    @Environment(RemoteMacs.self) private var macs
    @AppStorage("newSessionMac") private var macID = ""

    var body: some View {
        let clients = macs.clients.filter(\.canStartSession)
        if let client = clients.first(where: { $0.mac.id == macID }) ?? clients.first(where: { $0 === macs.primary }) ?? clients.first ?? macs.primary {
            NewSessionView(macs: clients.map(\.mac), macID: Binding { client.mac.id } set: { macID = $0 })
                .environment(client)
        }
    }
}

private struct NewSessionView: View {
    let macs: [RemoteMac]
    @Binding var macID: RemoteMac.ID

    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var prompt = ""
    @State private var agentID: String?
    @State private var modelChoice: [String: String] = [:]
    @State private var effortChoice: [String: String] = [:]
    @State private var usesWorktree = false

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
            sessionForm
                .navigationTitle("New Session")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Start", action: start)
                            .disabled(folder.isEmpty || agent?.needsPrompt == true && prompt.allSatisfy(\.isWhitespace))
                    }
                }
                .onChange(of: macID, initial: true) { client.loadLaunchOptions() }
                .onChange(of: client.folders, initial: true) {
                    if !client.folders.contains(folder) { folder = client.folders.first ?? "" }
                }
                .onChange(of: client.launchOptions, initial: true) {
                    usesWorktree = client.launchOptions?.startsInWorktree ?? false
                }
        }
    }

    private var sessionForm: some View {
        Form {
            if macs.count > 1 {
                Section {
                    Picker("Mac", selection: $macID) {
                        ForEach(macs) { Text($0.name).tag($0.id) }
                    }
                }
            }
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
            Section {
                TextField("What should \(agent?.name ?? "Claude") do?", text: $prompt, axis: .vertical)
                    .lineLimit(3...8)
            } footer: {
                if let agent, agent.needsPrompt == true { Text("\(agent.name) starts with your first message.") }
            }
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
