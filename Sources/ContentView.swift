import BerthCore
import GhosttyTerminal
import os
import SwiftUI

enum SidebarPosition: String {
    case left
    case right
}

struct ContentView: View {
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
    @AppStorage(WindowBackdrop.continuousGlassKey) private var continuousGlass = false
    @State private var sidebarYieldsToDiff = false
    @State private var keepsSidebarForDiff = false
    @State private var paneSidebarWidth = SessionPanel.idealWidth
    @State private var previousLauncherScope: LauncherMode?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var store = store
        let selected = store.tabs.first { $0.id == store.selectedTabID }
        let taskSource = store.backgroundTaskSource
        let isTrailing = sidebarPosition == .right
        let matchesTheme = matchesSidebarBackground && windowBackground != .glass
        let glass = GlassLayers(background: windowBackground, isContinuous: continuousGlass)
        let sidebarFill = matchesTheme ? store.theme.background?.opacity(1 - min(windowTransparency, WindowBackdrop.maxTransparency)) : nil
        let windowChrome = matchesTheme ? store.theme.background ?? store.theme.chrome : store.theme.chrome
        let reviewRoots = showsPanel ? store.sessionReviewModels.compactMap { $0.changes?.root } : []
        let folderWithoutRepository: String? = if showsPanel, let model = store.primaryReviewModel, case ReviewGitError.notARepository? = model.error { model.folder } else { nil }
        let handoffSessionID = store.selectedSessionID
        let reviewRequests = store.inbox?.count { $0.role == .reviewRequested } ?? 0
        let modeSwitcher = ModeSwitcher(store: store, isReviewEnabled: isReviewEnabled, isSimulatorEnabled: isSimulatorEnabled)
        // The measured toolbar adds 12 pt to the switcher and 8 pt per inset or item boundary.
        let switcherToolbarWidth = modeSwitcher.minimumWidth + 12
        let modeGap = !isTrailing && showsPanelSidebar ? max(0, paneSidebarWidth - switcherToolbarWidth - 2 * 8) : 0
        NavigationSplitView(columnVisibility: Binding(get: { isTrailing ? (showsPanelSidebar ? .all : .detailOnly) : leadingSessions }, set: setLeadingColumn)) {
            if isTrailing {
                measuredSessionPanel
                    .glassSidebarTint(fill: sidebarFill, hidesColumnBackground: glass.hidesColumnBackgrounds)
                    .toolbar(removing: isReviewEnabled ? nil : .sidebarToggle)
                    .navigationSplitViewColumnWidth(min: 220, ideal: panelSidebarWidth, max: 440)
            } else {
                Sidebar()
                    .glassSidebarTint(fill: sidebarFill, hidesColumnBackground: glass.hidesColumnBackgrounds)
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
                        guard store.persistsTabs, isDraggedByUser, width >= 220, abs(width - leadingSidebarWidth) >= 0.5 else { return }

                        DispatchQueue.main.async { leadingSidebarWidth = width }
                    }
                    .navigationSplitViewColumnWidth(min: 220, ideal: leadingSidebarWidth, max: 440)
            }
        } detail: {
            PanedSplit(store: store, isDiffLeading: isTrailing, isDiffCollapsed: !showsColumn, isTerminalBelow: isTerminalBelow, browserSidebarWidth: browserSidebarWidth)
                .background { SplitWidthSettled(isActive: showsColumn, isTerminalBelow: isTerminalBelow, onSettle: yieldSidebarIfCramped) }
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
                .overlay {
                    if let mode = store.launcherMode {
                        ZStack(alignment: .top) {
                            Color.clear
                                .contentShape(.rect)
                                .onTapGesture { store.launcherMode = nil }
                            Group {
                                if mode == .palette {
                                    CommandPaletteView(query: store.launcherQuery)
                                } else {
                                    Launcher(mode: mode, query: store.launcherQuery, previousScope: $previousLauncherScope)
                                }
                            }
                            .id(mode)
                            .padding(.top, 120)
                        }
                    }
                }
                .onChange(of: store.launcherMode) {
                    if store.launcherMode == nil { previousLauncherScope = nil }
                }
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
                    } else if glass.drawsInDetail {
                        WindowGlass()
                    } else if windowBackground == .darker || matchesTheme {
                        (store.theme.background ?? .clear)
                            .opacity(windowTransparency > 0 ? 1 - windowTransparency : 1)
                            .ignoresSafeArea()
                    }
                }
                .background {
                    if let selected, !store.isHarborShown {
                        TabTitle(tab: selected, terminal: selected.terminal, sessionTitle: store.sessionTitle(of: selected))
                    } else {
                        Color.clear.navigationTitle(store.isHarborShown ? "Harbor" : "Berth")
                    }
                }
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
                    SessionToolbar(store: store, isTrailing: isTrailing)
                    if isReviewEnabled, !isTrailing, !store.showsSessionToolbar, !showsPanelSidebar {
                        ToolbarItem(placement: .primaryAction) { panelToggle(symbol: "sidebar.right") }
                    }
                    if store.showsSessionToolbar {
                        ChangesToolbar(switcher: modeSwitcher, gapWidth: modeGap, isTrailing: isTrailing)
                    }
                    if isTrailing, !showsSessions {
                        if store.showsSessionToolbar { ToolbarSpacer(.fixed, placement: .primaryAction) }
                        ToolbarItem(placement: .primaryAction) { sessionsToggle }
                    }
                }
        }
        .inspector(isPresented: Binding(get: { isTrailing ? showsSessions : showsPanelSidebar }, set: setInspector)) {
            if isTrailing {
                Sidebar()
                    .listStyle(.sidebar)
                    .glassSidebarTint(fill: sidebarFill, hidesColumnBackground: glass.hidesColumnBackgrounds)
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
                    .glassSidebarTint(fill: sidebarFill, hidesColumnBackground: glass.hidesColumnBackgrounds)
                    .background(ScrollPocketSeparatorRemover())
                    .inspectorColumnWidth(min: 220, ideal: panelSidebarWidth, max: 440)
                    .toolbar {
                        if isReviewEnabled, !store.showsSessionToolbar { ToolbarItem(placement: .primaryAction) { panelToggle(symbol: "sidebar.right") } }
                    }
            }
        }
        .background {
            if glass.drawsAcrossWindow { WindowGlass() }
        }
        .containerBackground(for: .window) { WindowBackdrop(chrome: windowChrome, transparency: windowTransparency) }
        #if DEBUG
        .onAppear { if UserDefaults.standard.bool(forKey: "snapshotGlassLayers") { print(glass.summary) } }
        #endif
        .environment(\.openURL, store.linkOpeningAction)
        .environment(\.ghosttyTheme, store.theme)
        .preferredColorScheme(store.theme.isDark ? .dark : .light)
        .background(WindowChrome(color: windowChrome, transparency: windowTransparency))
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
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in store.isAppActive = false }
        .task(id: reviewRoots) { await store.watchReview(reviewRoots) }
        .task(id: folderWithoutRepository) { store.watchForRepository(in: folderWithoutRepository) }
        .onChange(of: showsPanel) {
            guard showsPanel else { return }

            Task { for model in store.sessionReviewModels { await model.load() } }
        }
        .task(id: taskSource) {
            if let taskSource, taskSource.agent.harness.usesTranscriptActivity {
                await store.backgroundTaskModel.observe(taskSource, store: store)
            }
        }
        .onChange(of: showsColumn) {
            guard !showsColumn else { return }

            sidebarYieldsToDiff = false
            keepsSidebarForDiff = false
        }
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
        .userActivity(SessionHandoff.activityType, isActive: handoffSessionID != nil) { activity in
            activity.isEligibleForHandoff = true
            activity.userInfo = [SessionHandoff.sessionIDKey: handoffSessionID ?? ""]
            activity.requiredUserInfoKeys = [SessionHandoff.sessionIDKey]
        }
        .overlay { AgentBrowserPrompt(access: store.browser.access) }
        .overlay { AgentBrowserPrompt(access: store.simulator.access) }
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
            Text(task.runsInForeground ? "“\(task.title)” runs inside the current turn. Stop Turn interrupts everything Claude is doing in this session, the same as pressing Esc." : "Claude can’t stop “\(task.title)” on its own from here. Stop Turn interrupts the current turn, the same as pressing Esc, and background subagents may keep running.")
        }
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
            Text("\((folder as NSString).abbreviatingWithTildeInPath) no longer exists, so Claude can’t start there.")
        }
    }
}

extension ContentView {
    private var showsPanel: Bool {
        isReviewEnabled && store.showsReviewPanel && !store.isHarborShown
    }

    private var showsColumn: Bool {
        store.shownPane != nil
    }

    private var showsPanelSidebar: Bool {
        showsColumn && store.shownPane != .browser
    }

    private var measuredSessionPanel: some View {
        SessionPanel()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                guard showsPanelSidebar, width >= 220 else { return }

                if store.persistsTabs, isDraggedByUser, abs(width - panelSidebarWidth) >= 0.5 { DispatchQueue.main.async { panelSidebarWidth = width } }
                guard abs(width - paneSidebarWidth) >= 0.5 else { return }

                DispatchQueue.main.async { paneSidebarWidth = width }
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

    private func panelToggle(symbol: String) -> some View {
        let action = AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges
        return Button(action.title, systemImage: symbol) { action.perform(on: store) }
            .help("\(action.title) (⇧⌘R)")
    }
}

// Reads the split's width in its own view so a live resize doesn't re-evaluate ContentView on every frame.
private struct SplitWidthSettled: View {
    let isActive: Bool
    let isTerminalBelow: Bool
    let onSettle: (Double) -> Void
    @State private var width = 0.0

    var body: some View {
        Color.clear
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            .task(id: isActive ? [width, isTerminalBelow ? 1 : 0] : [0]) {
                guard isActive, await (try? Task.sleep(for: .milliseconds(300))) != nil else { return }

                onSettle(width)
            }
    }
}

private struct PanedSplit: View {
    let store: Store
    let isDiffLeading: Bool
    let isDiffCollapsed: Bool
    let isTerminalBelow: Bool
    let browserSidebarWidth: CGFloat
    @State private var columnFrame = CGRect.zero

    var body: some View {
        let browserURL = store.shownPane == .browser ? store.browser.shownTab?.url : nil
        TerminalSplit(store: store, browserURL: browserURL, isDiffLeading: isDiffLeading, isDiffCollapsed: isDiffCollapsed, isTerminalBelow: isTerminalBelow, browserSidebarWidth: browserSidebarWidth) { frame in
            if columnFrame != frame { columnFrame = frame }
        }
        .overlay(alignment: .topLeading) { PaneTerminals(store: store, column: columnFrame) }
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
    let onColumnFrame: (CGRect) -> Void

    func makeNSViewController(context _: Context) -> TerminalSplitController {
        let split = TerminalSplitController()
        split.onColumnFrame = onColumnFrame
        let gap = GapSplitView()
        gap.onDragEnd = { [weak split] in split?.recordUserSize() }
        split.splitView = gap
        split.splitView.identifier = NSUserInterfaceItemIdentifier("terminalSplit")
        let terminal = NSHostingController(rootView: TerminalArea(store: store))
        let diff = NSHostingController(rootView: PaneHost(store: store))
        store.sessionPaneView = diff.view
        terminal.sizingOptions = []
        diff.sizingOptions = []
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
        split.onColumnFrame = onColumnFrame
        split.browserURL = browserURL
        split.browserSidebarWidth = browserSidebarWidth
        split.persistsSizes = store.persistsTabs
        guard let diff = split.diff, let terminal = split.terminal else { return }

        let terminalView = terminal.viewController.view
        let sessionInset = isTerminalBelow ? browserSidebarWidth : 0
        let insets = NSEdgeInsets(top: 0, left: isDiffLeading ? sessionInset : 0, bottom: 0, right: isDiffLeading ? 0 : sessionInset)
        let current = terminalView.additionalSafeAreaInsets
        if current.left != insets.left || current.right != insets.right {
            DispatchQueue.main.async { terminalView.additionalSafeAreaInsets = insets }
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
            split.splitView.layoutSubtreeIfNeeded()
            split.fitDiff(restoring: true)
        }
        guard diff.isCollapsed != isDiffCollapsed else { return }

        terminal.holdingPriority = .defaultLow
        diff.isCollapsed = isDiffCollapsed
        guard !isDiffCollapsed else { return }

        split.splitView.layoutSubtreeIfNeeded()
        split.fitDiff(restoring: true)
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

    var onColumnFrame: (CGRect) -> Void = { _ in }
    var browserURL: URL? { didSet { updateBrowserURL() } }
    var browserSidebarWidth: CGFloat = 0
    var persistsSizes = false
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

            let column = diff.flatMap { $0.isCollapsed ? nil : $0.viewController.view }
            let rect = column.map { $0.convert($0.bounds, to: view) } ?? .zero
            if column != nil, rect.width < 1 || rect.height < 1 { return }

            onColumnFrame(view.isFlipped || rect.isEmpty ? rect : CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height))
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

private struct TerminalArea: View {
    let store: Store
    @AppStorage(GeneralSettings.conversationKey) private var isConversationEnabled = false

    var body: some View {
        ZStack {
            ForEach(store.tabs.filter { $0.parentTabID == nil }) { tab in
                let isSelected = tab.id == store.mainTabID && !store.isHarborShown
                let model = isSelected && isConversationEnabled ? store.conversationModels[tab.id] : nil
                let showsSurface = isSelected && model == nil
                FrozenWhenHidden(isShown: showsSurface) {
                    TerminalSurfaceView(context: tab.terminal)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .opacity(showsSurface ? 1 : 0)
                .allowsHitTesting(showsSurface)
                .onChange(of: showsSurface, initial: true) { tab.terminal.isSurfaceVisible = showsSurface }
                .background { SelectsOnFocus(store: store, id: tab.id, terminal: tab.terminal) }
                if let model {
                    ConversationView(model: model, tab: tab)
                        .conversationTypography()
                }
            }
            if store.isHarborShown {
                Harbor()
            } else if store.tabs.isEmpty {
                ContentUnavailableView("No Open Session", systemImage: "terminal", description: Text("Pick a session in the sidebar, or start one with ⌘N."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if store.terminalSearch != nil, !store.isSearchingPaneTerminal {
                TerminalFindBar()
                    .padding(12)
            }
        }
        .background(store.theme.background ?? Color(nsColor: .textBackgroundColor))
        .overlay { CardBorder() }
        .environment(store)
        .environment(\.openURL, store.linkOpeningAction)
        .environment(\.ghosttyTheme, store.theme)
    }
}

private final class LatestSize {
    var value = CGSize.zero
}

private struct FrozenWhenHidden<Content: View>: View {
    let isShown: Bool
    @ViewBuilder let content: Content
    @State private var latest = LatestSize()
    @State private var frozen: CGSize?

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGSize.self, of: \.size) { size in
                latest.value = size
                if !isShown, frozen == nil { frozen = size }
            }
            .onChange(of: isShown) { frozen = isShown ? nil : latest.value }
            .overlay(alignment: .topLeading) {
                content.frame(width: isShown ? nil : frozen?.width, height: isShown ? nil : frozen?.height)
            }
    }
}

private struct TabTitle: View {
    let tab: Tab
    @ObservedObject var terminal: TerminalViewState
    let sessionTitle: String?

    var body: some View {
        Color.clear
            .navigationTitle(tab.title(terminalTitle: terminal.title, sessionTitle: sessionTitle))
            .navigationSubtitle((tab.folder as NSString).abbreviatingWithTildeInPath)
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
    func glassSidebarTint(fill: Color?, hidesColumnBackground: Bool) -> some View {
        scrollContentBackground(.hidden)
            .background {
                if let fill { fill.ignoresSafeArea() }
            }
            .background(ColumnBackgroundHider(isHidden: hidesColumnBackground))
    }
}

struct GlassLayers: Equatable {
    let drawsInDetail: Bool
    let drawsAcrossWindow: Bool
    let hidesColumnBackgrounds: Bool

    init(background: WindowBackground, isContinuous: Bool) {
        let continuous = isContinuous && background == .glass
        drawsInDetail = background == .glass && !continuous
        drawsAcrossWindow = continuous
        hidesColumnBackgrounds = continuous
    }

    var summary: String {
        "glass layers: detail \(drawsInDetail ? 1 : 0), window \(drawsAcrossWindow ? 1 : 0), column backgrounds \(hidesColumnBackgrounds ? "hidden" : "system")"
    }
}

private struct WindowGlass: View {
    var body: some View {
        // The oversized glass rim is clipped offscreen.
        Color.clear.glassEffect(.regular, in: .rect)
            .scaleEffect(x: 4, y: 1.2)
            .ignoresSafeArea()
    }
}

// SwiftUI has no macOS API to clear a split view column's own material, so Continuous Glass hides the effect views that sit beside the column's content on its way up to the split view.
private struct ColumnBackgroundHider: NSViewRepresentable {
    let isHidden: Bool

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context _: Context) {
        DispatchQueue.main.async {
            var child = view
            while let parent = child.superview, !(parent is NSSplitView) {
                for sibling in parent.subviews where sibling !== child && String(describing: type(of: sibling)).hasSuffix("EffectView") {
                    sibling.isHidden = isHidden
                }
                child = parent
            }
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
    static let continuousGlassKey = "continuousGlass"
    static let maxTransparency = 0.8

    let chrome: Color?
    let transparency: Double

    var body: some View {
        if transparency > 0 {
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

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context _: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }

            window.titlebarAppearsTransparent = color != nil
            window.isOpaque = transparency == 0
            window.backgroundColor = transparency > 0 ? .clear : color.map(NSColor.init) ?? .windowBackgroundColor
        }
    }
}
