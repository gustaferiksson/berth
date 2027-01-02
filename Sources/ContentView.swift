import BerthCore
import BerthUI
import GhosttyTerminal
import os
import SwiftUI

enum SidebarPosition: String {
    case left
    case right
}

struct ContentView: View {
    @AppStorage(GeneralSettings.localProjectsKey) private var projectsEnabled = false
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        WindowLayout(showsItems: !store.showsSessionContent, browserURL: store.isBrowserShown ? store.browser.shownTab?.url : nil)
            .equatable()
            .onChange(of: projectsEnabled, initial: true) {
                store.localProjectsEnabled = projectsEnabled
                if !projectsEnabled { store.selectedProject = nil }
            }
    }
}

private struct WindowLayout: View, Equatable {
    let showsItems: Bool
    let browserURL: URL?
    @Environment(Store.self) private var store
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @AppStorage("trailingSidebarWidth") private var trailingSidebarWidth = 300.0
    @AppStorage("leadingSidebarWidth") private var leadingSidebarWidth = Snapshot.sidebarWidth
    @AppStorage("panelSidebarWidth") private var panelSidebarWidth = SessionPanel.idealWidth
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @AppStorage("showsTrailingSidebar") private var showsTrailingSidebar = true
    @AppStorage(GeneralSettings.reviewKey) private var isReviewEnabled = false
    @AppStorage(SimulatorSettings.enabledKey) private var isSimulatorEnabled = false
    @AppStorage(GeneralSettings.conversationKey) private var isConversationEnabled = false
    @AppStorage(GeneralSettings.languageServersKey) private var areLanguageServersEnabled = false
    @AppStorage(GeneralSettings.terminalBelowKey) private var isTerminalBelow = false
    @AppStorage(WindowBackdrop.transparencyKey) private var windowTransparency = 0.0
    @AppStorage(WindowBackdrop.backgroundKey) private var windowBackground = WindowBackground.theme
    @AppStorage(WindowBackdrop.matchesSidebarKey) private var matchesSidebarBackground = false
    @State private var sidebarYieldsToDiff = false
    @State private var keepsSidebarForDiff = false
    @State private var paneSidebarWidth = SessionPanel.idealWidth
    @State private var panelWidthSettle = SettleTask()
    @State private var panel = PanelHost()
    @State private var previousLauncherScope: LauncherMode?
    @State private var hasShownItems = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.showsItems == rhs.showsItems && lhs.browserURL == rhs.browserURL
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        @Bindable var store = store
        let isTrailing = sidebarPosition == .right
        let matchesTheme = matchesSidebarBackground && windowBackground != .glass
        let sidebarFill = matchesTheme ? store.theme.background?.opacity(1 - min(windowTransparency, WindowBackdrop.maxTransparency)) : nil
        let windowChrome = matchesTheme ? store.theme.background ?? store.theme.chrome : store.theme.chrome
        let reviewRequests = store.inbox?.count { $0.role == .reviewRequested } ?? 0
        let modeSwitcher = ModeSwitcher(store: store, isReviewEnabled: isReviewEnabled, isSimulatorEnabled: isSimulatorEnabled)
        let sessionsWidth: CGFloat? = isTrailing && showsSessions ? trailingSidebarWidth : nil
        WindowSplit(showsPanel: isTrailing ? { showsPanelSidebar } : nil, visibility: $columnVisibility, yields: $sidebarYieldsToDiff, setVisibility: setLeadingColumn) {
            if isTrailing {
                measuredSessionPanel
                    .glassSidebarTint(fill: sidebarFill)
                    .toolbar(removing: isReviewEnabled ? nil : .sidebarToggle)
                    .navigationSplitViewColumnWidth(min: 220, ideal: panelSidebarWidth, max: 440)
            } else {
                SettledWidth(anchor: .topTrailing, minimum: 220) {
                    Sidebar()
                        .hotReloadable()
                }
                .glassSidebarTint(fill: sidebarFill)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
                    guard store.persistsTabs, isDraggedByUser, width >= 220, abs(width - leadingSidebarWidth) >= 0.5 else { return }

                    DispatchQueue.main.async { leadingSidebarWidth = width }
                }
                .navigationSplitViewColumnWidth(min: 220, ideal: leadingSidebarWidth, max: 440)
            }
        } detail: {
            PanedSplit(store: store, browserURL: browserURL, isDiffLeading: isTrailing, isTerminalBelow: isTerminalBelow, sidebarWidth: paneSidebarWidth, isShown: !showsItems)
                .background {
                    SplitWidthSettled(isTerminalBelow: isTerminalBelow, onSettle: yieldSidebarIfCramped) {
                        sidebarYieldsToDiff = false
                        keepsSidebarForDiff = false
                    }
                }
                .opacity(showsItems ? 0 : 1)
                .allowsHitTesting(!showsItems)
                .accessibilityHidden(showsItems)
                .overlay {
                    let showsList = store.sidebarSegment.itemKind != nil
                    if showsList || hasShownItems {
                        ItemsCentre()
                            .hotReloadable()
                            .opacity(showsList ? 1 : 0)
                            .allowsHitTesting(showsList)
                            .accessibilityHidden(!showsList)
                            .disabled(!showsList)
                            .onAppear { hasShownItems = true }
                    }
                    if store.selectedProject != nil {
                        ProjectCentre()
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
                .modifier(PanelColumnInsets(sessionsWidth: sessionsWidth, isTrailing: isTrailing, panelWidth: panelSidebarWidth, showsItems: showsItems))
                .overlay(alignment: .top) {
                    if let restart = store.updater.pendingRestart {
                        RestartBanner(version: restart.version, deadline: restart.deadline)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .bottom) {
                    if !store.preparingPullRequests.isEmpty {
                        PullRequestPreparingBanner(count: store.preparingPullRequests.count, number: store.preparingPullRequests.count == 1 ? store.preparingPullRequests.first?.number : nil)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: store.preparingPullRequests)
                .animation(.easeOut(duration: 0.2), value: store.updater.pendingRestart?.deadline)
                .background {
                    if windowBackground == .theme || matchesTheme, windowTransparency == 0 {
                        (windowChrome ?? .clear).ignoresSafeArea()
                    } else if windowBackground == .darker || matchesTheme {
                        (store.theme.background ?? .clear)
                            .opacity(windowTransparency > 0 ? 1 - windowTransparency : 1)
                            .ignoresSafeArea()
                    }
                }
                .background { WindowTitle(showsItems: showsItems) }
                .background { SelectedSessionWatchers(isReviewEnabled: isReviewEnabled) }
                .toolbar {
                    if reviewRequests > 0 {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                store.launcherRole = .reviewRequested
                                store.launcherMode = .pullRequests
                            } label: {
                                OcticonImage(.pullRequest)
                            }
                            .badge(reviewRequests)
                            .accessibilityLabel(Text("^[\(reviewRequests) pull request](inflect: true) to review"))
                            .help(Text("^[\(reviewRequests) pull request](inflect: true) waiting for your review"))
                        }
                    }
                    if reviewRequests > 0 {
                        ToolbarSpacer(.fixed, placement: .primaryAction)
                    }
                    SessionToolbar(store: store, isTrailing: isTrailing, showsItems: showsItems)
                    if isReviewEnabled, !isTrailing { PanelToggleItem(store: store, isHidden: showsItems) }
                    ChangesToolbar(store: store, switcher: modeSwitcher, paneSidebarWidth: paneSidebarWidth, isTrailing: isTrailing, showsItems: showsItems)
                    if isTrailing, !showsSessions { ToolbarItem(placement: .primaryAction) { sessionsToggle } }
                }
        }
        .modifier(PanelInspector(showsSessions: isTrailing ? { showsSessions } : nil, showsItems: showsItems, setInspector: setInspector) { inspectorPanel(sidebarFill: sidebarFill) })
        .background(alignment: .trailing) {
            if isReviewEnabled {
                PanelSlot(panel: panel, store: store, placement: .hidden)
                    .frame(width: panelSidebarWidth)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay { LauncherOverlay(previousScope: $previousLauncherScope) }
        .containerBackground(for: .window) { WindowBackdrop(chrome: windowChrome, transparency: windowTransparency, usesGlass: windowBackground == .glass) }
        .environment(\.openURL, store.linkOpeningAction)
        .environment(\.ghosttyTheme, store.theme)
        .preferredColorScheme(store.theme.isDark ? .dark : .light)
        .background(WindowChrome(color: windowChrome, transparency: windowTransparency, usesGlass: windowBackground == .glass))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.isAppActive = true
            store.refreshPullRequests()
            store.refreshInbox()
            store.refreshIssueInbox()
            store.projects.refresh()
            store.refreshLocalClones()
            Task {
                await store.refreshPlanUsage()
                await store.refreshCodexUsage()
                await store.refreshAntigravityUsage()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in store.isAppActive = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if (notification.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true { store.mainWindowBecameKey() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if (notification.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true { store.closeSeparateWindows() }
        }
        .task { for agent in Store.enabledAgents { await store.loadLaunchModels(agent) } }
        .onChange(of: isReviewEnabled) {
            if isReviewEnabled { store.prepareReviewModel() } else {
                store.reviewModels = [:]
                store.activeReviewRoots = [:]
            }
        }
        .onChange(of: isSimulatorEnabled) {
            if !isSimulatorEnabled { store.resetSimulatorPanes() }
        }
        .onChange(of: isConversationEnabled) { store.syncConversations() }
        .onChange(of: areLanguageServersEnabled) {
            guard !areLanguageServersEnabled else { return }

            for model in store.reviewModels.values { model.stopLanguages() }
        }
        .onChange(of: store.isStatsRequested) {
            guard store.isStatsRequested else { return }

            store.isStatsRequested = false
            openWindow(id: "stats")
        }
        .onChange(of: store.isSettingsRequested) {
            guard store.isSettingsRequested else { return }

            store.isSettingsRequested = false
            openSettings()
        }
        .overlay { AgentBrowserPrompt(access: store.browser.access) }
        .overlay { AgentBrowserPrompt(access: store.localSimulator.access) }
        .sheet(item: $store.editingGroup) { GroupEditor(group: $0) }
        .confirmationDialog("Delete “\(store.deletingGroup?.name ?? "")”?", isPresented: Binding(get: { store.deletingGroup != nil }, set: { if !$0 { store.deletingGroup = nil } }), presenting: store.deletingGroup) { group in
            Button("Delete Group", role: .destructive) { store.customGroups.removeAll { $0.id == group.id } }
        } message: { _ in
            Text("Its sessions go back to their automatic groups. No transcripts are deleted.")
        }
        .alert("Couldn’t Open Pull Request", isPresented: Binding(get: { store.pullRequestFailure != nil }, set: { if !$0 { store.pullRequestFailure = nil } }), presenting: store.pullRequestFailure) { _ in
        } message: { message in
            Text(message)
        }
        .alert("Couldn’t Show Pull Request in Review", isPresented: Binding(get: { store.showPullRequestFailure != nil }, set: { if !$0 { store.showPullRequestFailure = nil } }), presenting: store.showPullRequestFailure) { _ in
        } message: { message in
            Text(message)
        }
        .confirmationDialog("Stop the Whole Turn?", isPresented: Binding(get: { store.confirmingTurnStop != nil }, set: { if !$0 { store.confirmingTurnStop = nil } }), presenting: store.confirmingTurnStop) { _ in
            Button("Stop Turn", role: .destructive) { store.stopTurn() }
        } message: { task in
            Text(task.runsInForeground ? "“\(task.title)” runs inside the current turn. Stop Turn interrupts everything the agent is doing in this session, the same as pressing Esc." : "The agent can’t stop “\(task.title)” on its own from here. Stop Turn interrupts the current turn, the same as pressing Esc, and background subagents may keep running.")
        }
        .confirmationDialog(store.confirmingReopen?.name.map { Text("Reopen “\($0)”?") } ?? Text("Reopen ^[\(store.confirmingReopen?.tabs.count ?? 0) Session](inflect: true)?"), isPresented: Binding(get: { store.confirmingReopen != nil }, set: { if !$0 { store.confirmingReopen = nil } }), presenting: store.confirmingReopen) { _ in
            Button("Reopen", role: .destructive) { store.confirmReopen() }
        } message: { pending in
            Text("Reopening stops \(pending.stopping.formatted(.list(type: .and))), then restarts it so it can reach the local network again.")
        }
        .sheet(item: $store.confirmingUnload) { pending in
            UnloadConfirmSheet(pending: pending, cancel: { store.confirmingUnload = nil }, confirm: { store.confirmUnload() })
        }
        .sheet(item: $store.confirmingMove) { MoveSessionSheet(pending: $0) }
        .alert("Couldn’t Stop Subagent", isPresented: Binding(get: { store.subagentStopFailure != nil }, set: { if !$0 { store.subagentStopFailure = nil } }), presenting: store.subagentStopFailure) { _ in
        } message: { message in
            Text(message)
        }
        .alert("Couldn’t Stop Watching", isPresented: Binding(get: { store.stopWatchingFailure != nil }, set: { if !$0 { store.stopWatchingFailure = nil } }), presenting: store.stopWatchingFailure) { _ in
        } message: { message in
            Text(message)
        }
        .alert("Folder Not Found", isPresented: Binding(get: { store.missingFolder != nil }, set: { if !$0 { store.missingFolder = nil } }), presenting: store.missingFolder) { _ in
        } message: { folder in
            Text("\(MachinePath.display(folder)) no longer exists, so the agent can’t start there.")
        }
        .modifier(ProjectFailureAlert(store: store))
    }
}

extension WindowLayout {
    @ViewBuilder
    private func inspectorPanel(sidebarFill: Color?) -> some View {
        if sidebarPosition == .right {
            SettledWidth(anchor: .topLeading, minimum: 220) {
                Sidebar()
                    .hotReloadable()
            }
            .listStyle(.sidebar)
            .glassSidebarTint(fill: sidebarFill)
            .background(ScrollPocketSeparatorRemover())
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
                guard store.persistsTabs, isDraggedByUser, width >= 220, abs(width - trailingSidebarWidth) >= 0.5 else { return }

                DispatchQueue.main.async { trailingSidebarWidth = width }
            }
            .inspectorColumnWidth(min: 220, ideal: trailingSidebarWidth, max: 440)
            .toolbar {
                if showsSessions { ToolbarItem(placement: .primaryAction) { sessionsToggle } }
            }
        } else {
            measuredSessionPanel
                .glassSidebarTint(fill: sidebarFill)
                .background(ScrollPocketSeparatorRemover())
                .inspectorColumnWidth(min: 220, ideal: panelSidebarWidth, max: 440)
        }
    }

    private var showsPanelSidebar: Bool {
        store.shownPane.map { $0 != .browser } == true && !showsItems
    }

    private var measuredSessionPanel: some View {
        SettledWidth(anchor: sidebarPosition == .right ? .topTrailing : .topLeading, minimum: 220) {
            PanelSlot(panel: panel, store: store, placement: .column)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            guard showsPanelSidebar, width >= 220 else { return }

            if store.persistsTabs, isDraggedByUser, abs(width - panelSidebarWidth) >= 0.5 { DispatchQueue.main.async { panelSidebarWidth = width } }
            guard abs(width.rounded() - paneSidebarWidth) >= 1 else { return }

            let isDragged = isDraggedByUser
            panelWidthSettle.task?.cancel()
            panelWidthSettle.task = Task {
                if !isDragged, await (try? Task.sleep(for: SettleTask.delay)) == nil { return }

                paneSidebarWidth = width.rounded()
            }
        }
    }

    private var isDraggedByUser: Bool {
        NSEvent.pressedMouseButtons & 1 != 0 && NSApp.keyWindow?.inLiveResize != true
    }

    private var browserSidebarWidth: CGFloat {
        store.shownPane == .browser ? paneSidebarWidth : 0
    }

    // The column and inspector echo programmatic changes and keep calling setters built for the other sidebar position, so these read live state and drop no-ops.
    private func setLeadingColumn(_ visibility: NavigationSplitViewVisibility) {
        if sidebarPosition == .left {
            if visibility != leadingSessions { setSessions(visibility) }
        } else if (visibility != .detailOnly) != showsPanelSidebar, store.shownPane != .browser, !store.isHarborShown {
            paneLog.info("leading column \(visibility == .detailOnly ? "hidden" : "shown", privacy: .public) shown \(store.shownPane?.rawValue ?? "none", privacy: .public)")
            if visibility == .detailOnly { store.hideSessionPanel() } else if isReviewEnabled { store.showsReviewPanel = true }
        }
    }

    private func setInspector(_ isPresented: Bool) {
        if sidebarPosition == .right {
            if isPresented != showsSessions { setSessions(isPresented ? .all : .detailOnly) }
        } else if isPresented != showsPanelSidebar, store.shownPane != .browser, !store.isHarborShown {
            paneLog.info("inspector presented \(isPresented) shown \(store.shownPane?.rawValue ?? "none", privacy: .public)")
            if !isPresented { store.hideSessionPanel() } else if isReviewEnabled { store.showsReviewPanel = true }
        }
    }

    private var leadingSessions: NavigationSplitViewVisibility {
        sidebarYieldsToDiff ? .detailOnly : columnVisibility
    }

    private var showsSessions: Bool {
        !sidebarYieldsToDiff && (sidebarPosition == .right ? showsTrailingSidebar : columnVisibility != .detailOnly)
    }

    private func setSessions(_ visibility: NavigationSplitViewVisibility) {
        sidebarYieldsToDiff = false
        if visibility != .detailOnly { keepsSidebarForDiff = true }
        if sidebarPosition == .right { showsTrailingSidebar = visibility != .detailOnly } else { columnVisibility = visibility }
    }

    private func yieldSidebarIfCramped(splitWidth: Double) {
        let widthWithPanel = splitWidth - browserSidebarWidth
        guard showsSessions, !keepsSidebarForDiff, widthWithPanel > 0, widthWithPanel < TerminalSplit.diffMinimum + (isTerminalBelow ? 1 : TerminalSplit.terminalMinimum + 1) else { return }

        if columnVisibility == .automatic { columnVisibility = .all }
        sidebarYieldsToDiff = true
    }

    private var sessionsToggle: some View {
        Button(showsSessions ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.right") {
            setSessions(showsSessions ? .detailOnly : .all)
        }
        .help(showsSessions ? "Hide Sidebar" : "Show Sidebar")
    }
}

private struct WindowSplit<Sidebar: View, Detail: View>: View {
    let showsPanel: (@MainActor () -> Bool)?
    @Binding var visibility: NavigationSplitViewVisibility
    @Binding var yields: Bool
    let setVisibility: @MainActor (NavigationSplitViewVisibility) -> Void
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let detail: Detail

    var body: some View {
        let _ = leading
        // NavigationSplitView reads the getter right after calling the setter; a value captured in body undoes the change and loops.
        NavigationSplitView(columnVisibility: Binding(get: { leading }, set: setVisibility)) {
            sidebar
        } detail: {
            detail
        }
    }

    private var leading: NavigationSplitViewVisibility {
        showsPanel.map { $0() ? .all : .detailOnly } ?? (yields ? .detailOnly : visibility)
    }
}

private struct WindowTitle: View {
    let showsItems: Bool
    @Environment(Store.self) private var store

    var body: some View {
        if showsItems {
            Color.clear.navigationTitle(store.selectedProject != nil ? "Projects" : store.itemLists.query.scope.title).navigationSubtitle("")
        } else if let selected = store.tabs.first(where: { $0.id == store.selectedTabID }), !store.isHarborShown {
            TabTitle(tab: selected, sessionTitle: store.sessionTitle(of: selected))
        } else {
            Color.clear.navigationTitle(store.isHarborShown ? "Harbor" : "Berth")
        }
    }
}

private struct SelectedSessionWatchers: View {
    let isReviewEnabled: Bool
    @Environment(Store.self) private var store

    var body: some View {
        let showsPanel = isReviewEnabled && store.showsReviewPanel && !store.isHarborShown
        let isReachable = store.sessionTab.map { store.machines.canReach($0.cwd) } ?? true
        let isCutOff = if case ReviewGitError.elsewhere? = store.primaryReviewModel?.error { true } else { false }
        let reviewRoots = showsPanel && isReachable ? store.sessionReviewModels.compactMap { $0.changes?.root ?? $0.folder } : []
        let folderWithoutRepository: String? = if showsPanel, let model = store.primaryReviewModel, case ReviewGitError.notARepository? = model.error { model.folder } else { nil }
        let showsTasks = store.shownPane == .tasks || store.selectedConversationIsVisible || store.selectedSubagentTab != nil
        let taskSource = showsTasks ? store.backgroundTaskSource : nil
        let handoffSessionID = store.selectedSessionID
        Color.clear
            .task(id: reviewRoots) { await store.watchReview(reviewRoots) }
            .task(id: folderWithoutRepository) { store.watchForRepository(in: folderWithoutRepository) }
            .onChange(of: [isReachable, isCutOff]) {
                guard showsPanel, isReachable == isCutOff else { return }

                store.refreshFiles()
            }
            .onChange(of: showsPanel) {
                guard showsPanel else { return }

                Task { for model in store.sessionReviewModels { await model.load() } }
            }
            .task(id: taskSource) {
                if let taskSource, taskSource.reader.harness.usesTranscriptActivity {
                    await store.backgroundTaskModel.observe(taskSource, store: store)
                }
            }
            .userActivity(SessionHandoff.activityType, isActive: handoffSessionID != nil) { activity in
                activity.isEligibleForHandoff = true
                activity.userInfo = [SessionHandoff.sessionIDKey: handoffSessionID ?? ""]
                activity.requiredUserInfoKeys = [SessionHandoff.sessionIDKey]
            }
    }
}

private struct LauncherOverlay: View {
    @Binding var previousScope: LauncherMode?
    @Environment(Store.self) private var store

    var body: some View {
        ZStack(alignment: .top) {
            if let mode = store.launcherMode {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { store.launcherMode = nil }
                Group {
                    if mode == .palette {
                        CommandPaletteView(query: store.launcherQuery, store: store)
                    } else {
                        Launcher(mode: mode, query: store.launcherQuery, previousScope: $previousScope)
                    }
                }
                .id(mode)
                .padding(.top, 120)
            }
        }
        .onChange(of: store.launcherMode) {
            if store.launcherMode == nil { previousScope = nil }
        }
        .onChange(of: store.launcherMode != nil) { _, isOpen in
            if isOpen, NSApp.keyWindow is SeparateTabWindow { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil) }
        }
    }
}

// Reads the split's width in its own view so a live resize doesn't re-evaluate WindowLayout on every frame.
private struct SplitWidthSettled: View {
    let isTerminalBelow: Bool
    let onSettle: (Double) -> Void
    let onHide: () -> Void
    @Environment(Store.self) private var store
    @State private var width = 0.0

    var body: some View {
        let isActive = store.shownPane != nil
        Color.clear
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            .task(id: isActive ? [width, isTerminalBelow ? 1 : 0] : [0]) {
                guard isActive, await (try? Task.sleep(for: .milliseconds(300))) != nil else { return }

                onSettle(width)
            }
            .onChange(of: isActive) {
                if !isActive { onHide() }
            }
    }
}

// Reads the shown pane in its own modifier so a panel toggle doesn't re-evaluate WindowLayout and re-root every column.
private struct ProjectFailureAlert: ViewModifier {
    let store: Store

    func body(content: Content) -> some View {
        content.alert("Couldn’t Open Project", isPresented: Binding(get: { store.projectFailure != nil }, set: { if !$0 { store.projectFailure = nil } }), presenting: store.projectFailure) { _ in
        } message: { message in
            Text(message)
        }
    }
}

private struct PanelInspector<Panel: View>: ViewModifier {
    let showsSessions: (@MainActor () -> Bool)?
    let showsItems: Bool
    let setInspector: @MainActor (Bool) -> Void
    @ViewBuilder let panel: Panel
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        // swiftlint:disable:next redundant_discardable_let - reads shownPane in body so a panel toggle redraws this modifier
        let _ = isPresented
        content.inspector(isPresented: Binding(get: { isPresented }, set: setInspector)) { panel }
    }

    private var isPresented: Bool {
        showsSessions?() ?? (store.shownPane.map { $0 != .browser } == true && !showsItems)
    }
}

private struct PanelColumnInsets: ViewModifier {
    let sessionsWidth: CGFloat?
    let isTrailing: Bool
    let panelWidth: CGFloat
    let showsItems: Bool
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        let showsPanel = !isTrailing && store.shownPane.map { $0 != .browser } == true && !showsItems
        content.modifier(SettledColumnInsets(inspectorWidth: isTrailing ? sessionsWidth : showsPanel ? panelWidth : nil))
    }
}

private struct PanedSplit: View {
    let store: Store
    let browserURL: URL?
    let isDiffLeading: Bool
    let isTerminalBelow: Bool
    let sidebarWidth: CGFloat
    let isShown: Bool
    @State private var column = PaneColumn()

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let shownPane = store.shownPane
        let isDiffCollapsed = shownPane == nil
        let browserSidebarWidth = shownPane == .browser ? sidebarWidth : 0
        FrozenWhenHidden(isShown: isShown) {
            TerminalSplit(store: store, browserURL: browserURL, isDiffLeading: isDiffLeading, isDiffCollapsed: isDiffCollapsed, isTerminalBelow: isTerminalBelow, browserSidebarWidth: browserSidebarWidth, column: column)
                .overlay(alignment: .topLeading) { PaneTerminals(store: store, column: column) }
        }
    }
}

private struct TerminalSplit: NSViewControllerRepresentable {
    static let diffMinimum = 440.0
    static let terminalMinimum = 360.0
    static let belowMinimum = 160.0
    static let gap = 8.0

    let store: Store
    let browserURL: URL?
    let isDiffLeading: Bool
    let isDiffCollapsed: Bool
    let isTerminalBelow: Bool
    let browserSidebarWidth: CGFloat
    let column: PaneColumn

    func makeNSViewController(context _: Context) -> TerminalSplitController {
        let split = TerminalSplitController()
        split.column = column
        let gap = GapSplitView()
        gap.onDragEnd = { [weak split] in split?.recordUserSize() }
        split.splitView = gap
        split.splitView.identifier = NSUserInterfaceItemIdentifier("terminalSplit")
        let terminal = NSHostingController(rootView: TerminalArea(store: store, insets: EdgeInsets()))
        let diff = NSHostingController(rootView: PaneHost(store: store))
        store.sessionPaneView = diff.view
        terminal.sizingOptions = []
        diff.sizingOptions = []
        // The window's sidebar and inspector float over the split while they animate; their safe area would relay out both columns every frame.
        terminal.safeAreaRegions = []
        diff.safeAreaRegions = []
        for card in [terminal.view, diff.view] {
            card.wantsLayer = true
            card.layer?.cornerRadius = CardBorder.radius
            card.layer?.cornerCurve = .continuous
            card.layer?.masksToBounds = true
        }
        let terminalItem = NSSplitViewItem(viewController: terminal)
        let diffItem = NSSplitViewItem(viewController: diff)
        diffItem.canCollapse = true
        diffItem.isCollapsed = isDiffCollapsed
        split.splitView.isVertical = !isTerminalBelow
        split.splitViewItems = isDiffLeading || isTerminalBelow ? [diffItem, terminalItem] : [terminalItem, diffItem]
        return split
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController _: TerminalSplitController, context _: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSViewController(_ split: TerminalSplitController, context _: Context) {
        split.column = column
        split.browserURL = browserURL
        split.browserSidebarWidth = browserSidebarWidth
        split.persistsSizes = store.persistsTabs
        guard let diff = split.diff, let terminal = split.terminal else { return }

        let sessionInset = isTerminalBelow ? browserSidebarWidth : 0
        let insets = EdgeInsets(top: 0, leading: isDiffLeading ? sessionInset : 0, bottom: 0, trailing: isDiffLeading ? 0 : sessionInset)
        if let area = terminal.viewController as? NSHostingController<TerminalArea>, area.rootView.insets != insets {
            DispatchQueue.main.async { area.rootView = TerminalArea(store: store, insets: insets) }
        }
        let leadsDiff = isDiffLeading || isTerminalBelow
        let flipsOrientation = split.splitView.isVertical == isTerminalBelow
        if flipsOrientation {
            terminal.holdingPriority = .defaultLow
            split.splitView.isVertical = !isTerminalBelow
        }
        if (split.splitViewItems.first === diff) != leadsDiff {
            split.removeSplitViewItem(diff)
            split.insertSplitViewItem(diff, at: leadsDiff ? 0 : 1)
        }
        if flipsOrientation {
            split.splitView.adjustSubviews()
            // swiftlint:disable:next forced_layout - the flip keeps the split's size, and fitDiff reads the panes in their new orientation
            split.splitView.layoutSubtreeIfNeeded()
            split.fitDiff(restoring: true)
        }
        split.expandsDiff = !isDiffCollapsed && diff.isCollapsed
        if split.expandsDiff { split.view.needsLayout = true }
        guard isDiffCollapsed, !diff.isCollapsed else { return }

        terminal.holdingPriority = .defaultLow
        diff.isCollapsed = true
    }
}

private final class GapSplitView: NSSplitView {
    var onDragEnd: () -> Void = {}

    override func mouseDown(with event: NSEvent) {
        let before = arrangedSubviews.map(\.frame)
        super.mouseDown(with: event)
        if before != arrangedSubviews.map(\.frame) { onDragEnd() }
    }

    override var dividerThickness: CGFloat { subviews.contains(where: isSubviewCollapsed) ? 0 : TerminalSplit.gap }

    override func drawDivider(in _: NSRect) {}
}

// Width minimums as constraints (minimumThickness too) loop AppKit's constraint pass until it throws once the window can't fit them, so the divider is moved after layout instead.
final class TerminalSplitController: NSSplitViewController {
    static let belowRatioKey = "reviewTerminalBelowRatio"
    static let belowRatioDefault = 0.6
    static let sessionWidthKey = "paneSessionWidth"
    static let diffWidthDefault = 760.0
    private static let sessionHoldingPriority: NSLayoutConstraint.Priority = .defaultLow + 1

    var diff: NSSplitViewItem? {
        splitViewItems.first { $0.viewController is NSHostingController<PaneHost> }
    }

    var terminal: NSSplitViewItem? {
        splitViewItems.first { $0.viewController is NSHostingController<TerminalArea> }
    }

    var column: PaneColumn?
    var browserURL: URL? { didSet { updateBrowserURL() } }
    var browserSidebarWidth: CGFloat = 0
    var persistsSizes = false
    var expandsDiff = false
    private var belowRatio = UserDefaults.standard.object(forKey: belowRatioKey) as? Double ?? belowRatioDefault
    private var sessionWidth = UserDefaults.standard.object(forKey: sessionWidthKey) as? Double
    private var laidOutSize = CGSize.zero
    private var laidOutWindowWidth: CGFloat?

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        reportColumnFrame()
    }

    func recordUserSize() {
        guard let diff, !diff.isCollapsed, let terminal else { return }

        if splitView.isVertical {
            sessionWidth = terminal.viewController.view.frame.width
            if persistsSizes { UserDefaults.standard.set(sessionWidth, forKey: Self.sessionWidthKey) }
        } else {
            belowRatio = diff.viewController.view.frame.height / (splitView.bounds.height - splitView.dividerThickness)
            if persistsSizes { UserDefaults.standard.set(belowRatio, forKey: Self.belowRatioKey) }
        }
    }

    // The diff opens once the split has the width the same update gave it (an inspector toggle changes both) and takes its own width on the next turn, outside the inspector's layout, so the session reflows once.
    override func viewWillLayout() {
        super.viewWillLayout()
        guard expandsDiff, let diff, let terminal else { return }

        expandsDiff = false
        terminal.holdingPriority = .defaultLow
        diff.isCollapsed = false
        DispatchQueue.main.async { [weak self] in self?.fitDiff(restoring: true) }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateBrowserURL()
        reportColumnFrame()
        let windowWidth = view.window?.frame.width
        let windowWidthChanged = laidOutWindowWidth != windowWidth
        laidOutWindowWidth = windowWidth
        guard splitView.bounds.size != laidOutSize else { return }

        let isInitialLayout = laidOutSize == .zero
        let shouldFit = !splitView.isVertical || sessionWidth != nil || terminal?.holdingPriority != Self.sessionHoldingPriority || windowWidthChanged
        laidOutSize = splitView.bounds.size
        // Builds the collapsed pane's view graph at launch, which the first Changes open otherwise pays for (about 50 ms).
        if isInitialLayout, diff?.isCollapsed == true, let host = diff?.viewController as? NSHostingController<PaneHost>,
           UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) {
            let size = CGSize(width: Self.diffWidthDefault, height: laidOutSize.height)
            DispatchQueue.main.async { _ = host.sizeThatFits(in: size) }
        }
        if shouldFit {
            DispatchQueue.main.async { [weak self] in self?.fitDiff(restoring: isInitialLayout || self?.sessionWidth != nil && self?.splitView.isVertical == true) }
        }
    }

    private func updateBrowserURL() {
        let url = browserURL.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        guard let window = view.window, window.representedURL != url else { return }

        window.representedURL = url
        window.setAccessibilityDocument(url?.absoluteString)
    }

    override func splitView(_ splitView: NSSplitView, constrainSplitPosition proposed: CGFloat, ofSubviewAt _: Int) -> CGFloat {
        if !splitView.isVertical {
            return min(max(proposed, TerminalSplit.belowMinimum), splitView.bounds.height - TerminalSplit.belowMinimum - splitView.dividerThickness)
        }
        guard browserSidebarWidth > 0 else { return proposed }

        let available = splitView.bounds.width - splitView.dividerThickness
        let reserve = min(browserSidebarWidth, available)
        return splitViewItems.first === diff ? max(proposed, reserve) : min(proposed, available - reserve)
    }

    private func reportColumnFrame() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            let columnView = diff.flatMap { $0.isCollapsed ? nil : $0.viewController.view }
            let rect = columnView.map { $0.convert($0.bounds, to: view) } ?? .zero
            if columnView != nil, rect.width < 1 || rect.height < 1 { return }

            let frame = view.isFlipped || rect.isEmpty ? rect : CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
            if column?.frame != frame { column?.frame = frame }
        }
    }

    func fitDiff(restoring: Bool) {
        guard let diff, !diff.isCollapsed else { return }

        let isBelow = !splitView.isVertical
        let total = isBelow ? splitView.bounds.height : splitView.bounds.width
        let available = total - splitView.dividerThickness
        guard available > 0 else { return }

        let sidebar = isBelow ? 0 : min(browserSidebarWidth, available)
        let sharedWidth = available - sidebar
        let current = isBelow ? diff.viewController.view.frame.height : diff.viewController.view.frame.width
        let terminalMinimum = isBelow ? TerminalSplit.belowMinimum : min(TerminalSplit.terminalMinimum, sharedWidth * 0.6)
        let diffMinimum = isBelow ? TerminalSplit.belowMinimum : min(TerminalSplit.diffMinimum, sharedWidth - terminalMinimum) + sidebar
        let remembered = isBelow ? belowRatio * available : sessionWidth.map { available - $0 } ?? Self.diffWidthDefault
        let size = min(max(restoring ? remembered : current, diffMinimum), max(diffMinimum, available - terminalMinimum))
        if abs(size - current) >= 1 {
            splitView.setPosition(splitViewItems.first === diff ? size : available - size, ofDividerAt: 0)
        }
        if !isBelow, let terminal, terminal.holdingPriority != Self.sessionHoldingPriority, terminal.viewController.view.frame.width > 0, diff.viewController.view.frame.width > 0 {
            terminal.holdingPriority = Self.sessionHoldingPriority
        }
    }
}

struct TerminalArea: View {
    let store: Store
    let insets: EdgeInsets

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        ZStack {
            ForEach(store.tabs) { tab in
                if tab.parentTabID == nil, store.separateWindows[tab.id] == nil {
                    TerminalAreaTab(store: store, tab: tab, presentation: store.presentation(of: tab.id))
                }
            }
            if store.isHarborShown {
                Harbor()
            } else if let main = store.mainTabID, store.separateWindows[main] != nil {
                ContentUnavailableView {
                    Label("In a Separate Window", systemImage: "macwindow.on.rectangle")
                } actions: {
                    Button("Show Window") { store.showSeparateWindow(main) }
                }
            } else if store.tabs.isEmpty {
                ContentUnavailableView("No Open Session", systemImage: "terminal", description: Text("Pick a session in the sidebar, or start one with ⌘N."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if let search = store.terminalSearch, !store.isSearchingPaneTerminal, !store.tabs.contains(where: { $0.terminal === search.terminal && store.separateWindows[$0.id] != nil }) {
                TerminalFindBar()
                    .padding(12)
            }
        }
        .background(store.theme.background ?? Color(nsColor: .textBackgroundColor))
        .overlay { CardBorder() }
        .safeAreaPadding(insets)
        .environment(store)
        .environment(\.openURL, store.linkOpeningAction)
        .environment(\.ghosttyTheme, store.theme)
    }
}

struct TerminalAreaTab: View {
    let store: Store
    let tab: Tab
    let presentation: TabPresentation

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let showsSurface = presentation.showsSurface
        FrozenWhenHidden(isShown: showsSurface) {
            TerminalSurfaceView(context: tab.terminal)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .opacity(showsSurface ? 1 : 0)
        .allowsHitTesting(showsSurface)
        .onChange(of: showsSurface, initial: true) {
            tab.terminal.isSurfaceVisible = showsSurface
        }
        .onChange(of: showsSurface || presentation.showsConversation, initial: true) { _, isShown in
            if isShown { tab.remote?.show() }
        }
        .background { SelectsOnFocus(store: store, id: tab.id, terminal: tab.terminal) }
        .overlay {
            if showsSurface, let remote = tab.remote { RemoteSurfaceStatus(remote: remote) }
        }
        if let model = presentation.conversation {
            let showsConversation = presentation.showsConversation
            FrozenWhenHidden(isShown: showsConversation) {
                ConversationView(model: model, tab: tab)
                    .hotReloadable()
                    .conversationTypography()
            }
            .environment(\.conversationIsShown, showsConversation)
            .overlay { if let remote = tab.remote { RemoteSurfaceStatus(remote: remote) } }
            .opacity(showsConversation ? 1 : 0)
            .allowsHitTesting(showsConversation)
            .accessibilityHidden(!showsConversation)
            // swiftlint:disable:next rekeyed_subtree - TerminalAreaTab is keyed by tab.id; resets per-model scroll and selection only on /clear, handoff or reload
            .id(ObjectIdentifier(model))
        }
    }
}

private final class LatestSize {
    var value = CGSize.zero
}

// The diff column's frame in the split, read only by the pane terminals floating over it.
@Observable
final class PaneColumn {
    var frame = CGRect.zero
}

// The sidebar and inspector float over the detail and animate its safe area every frame. The content follows a dragged divider every frame and takes a toggled column's new inset once it settles, so it lays out once per toggle, at the final width, while the column slides. An inspector toggle takes the inspector's ideal width as its cover in its own frame, so the detail resizes once, together with what the toggle changes in it.
struct SettledColumnInsets: ViewModifier {
    let inspectorWidth: CGFloat?
    @State private var applied: EdgeInsets?
    @State private var settle = SettleTask()
    @State private var coversInspector = false

    func body(content: Content) -> some View {
        let trailing = applied?.trailing ?? 0
        ColumnInsetPadding(leading: applied?.leading ?? 0, trailing: coversInspector && trailing == 0 ? inspectorWidth ?? 0 : trailing) { content }
            .ignoresSafeArea(.container, edges: .horizontal)
            // swiftlint:disable:next animated_column_inset - the one reader; it applies drags at once and toggles once the column settles
            .onGeometryChange(for: EdgeInsets.self) { EdgeInsets(top: 0, leading: $0.safeAreaInsets.leading, bottom: 0, trailing: $0.safeAreaInsets.trailing) } action: { insets in
                settle.task?.cancel()
                guard applied != nil else {
                    applied = insets
                    return
                }
                guard applied != insets else { return }
                guard !SettleTask.isLive else {
                    applied = insets
                    coversInspector = false
                    return
                }

                settle.task = Task {
                    guard await (try? Task.sleep(for: SettleTask.delay)) != nil else { return }

                    applied = insets
                    coversInspector = false
                }
            }
            .onChange(of: inspectorWidth != nil) { coversInspector = inspectorWidth != nil }
    }
}

private struct ColumnInsetPadding: Layout {
    let leading: CGFloat
    let trailing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        if let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite {
            return CGSize(width: width, height: height)
        }

        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width.map { max(0, $0 - leading - trailing) }, height: proposal.height)) ?? .zero
        return CGSize(width: proposal.width.map { max($0, size.width) } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX + leading, y: bounds.minY), proposal: ProposedViewSize(width: max(0, bounds.width - leading - trailing), height: bounds.height))
    }
}

private struct FrozenWhenHidden<Content: View>: View {
    let isShown: Bool
    @ViewBuilder let content: Content
    @State private var latest = LatestSize()
    // swiftlint:disable:next geometry_state - written once when the view hides
    @State private var frozen: CGSize?

    var body: some View {
        FrozenLayout(frozen: isShown ? nil : frozen) { content }
            .onGeometryChange(for: CGSize.self, of: \.size) { size in
                latest.value = size
                if !isShown, frozen == nil { frozen = size }
            }
            .onChange(of: isShown) { frozen = isShown ? nil : latest.value }
    }
}

private struct FrozenLayout: Layout {
    let frozen: CGSize?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard frozen == nil else { return proposal.replacingUnspecifiedDimensions() }

        return subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(frozen ?? bounds.size))
        }
    }
}

struct TabTitle: View {
    let tab: Tab
    let sessionTitle: String?

    var body: some View {
        Color.clear
            .navigationTitle(tab.title(terminalTitle: tab.label.title, sessionTitle: sessionTitle))
            .navigationSubtitle(MachinePath.display(tab.folder))
    }
}

struct CardBorder: View {
    static let radius = 12.0

    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
            .strokeBorder(theme.foreground.opacity(0.1))
            .allowsHitTesting(false)
    }
}

struct Hairline: View {
    let axis: Axis
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(theme.foreground.opacity(0.1))
            .frame(width: axis == .vertical ? 1 / displayScale : nil, height: axis == .horizontal ? 1 / displayScale : nil)
    }
}

private extension View {
    func glassSidebarTint(fill: Color?) -> some View {
        scrollContentBackground(.hidden)
            .background {
                if let fill { fill.ignoresSafeArea() }
            }
    }
}

// AppKit gives an inspector column's scroll pocket a thin-film edge with a separator line, and no public API turns it off.
private struct ScrollPocketSeparatorRemover: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context _: Context) {
        DispatchQueue.main.async {
            var candidates = view.superview?.superview.map { [$0] } ?? []
            while let next = candidates.popLast() {
                if next.responds(to: Selector(("setAllowsSeparator:"))) { next.setValue(false, forKey: "allowsSeparator") }
                candidates.append(contentsOf: next.subviews)
            }
        }
    }
}

enum WindowBackground: String, CaseIterable {
    case theme, glass, darker
}

struct WindowBackdrop: View {
    static let transparencyKey = "windowTransparency"
    static let backgroundKey = "windowBackground"
    static let matchesSidebarKey = "matchesSidebarBackground"
    static let maxTransparency = 0.8

    let chrome: Color?
    let transparency: Double
    var usesGlass = false

    var body: some View {
        if usesGlass {
            Rectangle().fill(.regularMaterial)
        } else if transparency > 0 {
            ZStack {
                BehindWindowBlur()
                (chrome ?? Color(nsColor: .windowBackgroundColor)).opacity(1 - min(transparency, Self.maxTransparency))
            }
        } else {
            chrome ?? .clear
        }
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView {
        // swiftlint:disable:next hand_rolled_material
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_: NSView, context _: Context) {}
}

struct WindowChrome: NSViewRepresentable {
    let color: Color?
    var transparency = 0.0
    var usesGlass = false

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context _: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }

            let translucent = transparency > 0 || usesGlass
            window.titlebarAppearsTransparent = color != nil || usesGlass
            window.isOpaque = !translucent
            window.backgroundColor = translucent ? .clear : color.map(NSColor.init) ?? .windowBackgroundColor
        }
    }
}
