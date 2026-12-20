import AppKit
import BerthCore
import BerthUI
import SwiftUI

@MainActor
@Observable
final class WindowColumns {
    static let isEnabled = UserDefaults.standard.bool(forKey: "windowSplitController")

    var panelWidth = UserDefaults.standard.object(forKey: WindowSplitController.panelWidthKey) as? Double ?? SessionPanel.idealWidth
    var showsSessions = UserDefaults.standard.string(forKey: "sidebarPosition") != SidebarPosition.right.rawValue || UserDefaults.standard.object(forKey: "showsTrailingSidebar") as? Bool ?? true
    @ObservationIgnored weak var controller: WindowSplitController?
}

struct WindowSplitHost: View {
    let store: Store
    let columns: WindowColumns
    let isTrailing: Bool
    let showsItems: Bool

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        WindowSplit(store: store, columns: columns, isTrailing: isTrailing, showsPanel: store.shownPane.map { $0 != .browser } == true && !showsItems)
            .ignoresSafeArea()
    }
}

private struct WindowSplit: NSViewControllerRepresentable {
    let store: Store
    let columns: WindowColumns
    let isTrailing: Bool
    let showsPanel: Bool

    func makeNSViewController(context _: Context) -> WindowSplitController {
        let controller = WindowSplitController(store: store, columns: columns, isTrailing: isTrailing, showsPanel: showsPanel)
        columns.controller = controller
        return controller
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController _: WindowSplitController, context _: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSViewController(_ controller: WindowSplitController, context _: Context) {
        controller.update(isTrailing: isTrailing, showsPanel: showsPanel)
    }
}

final class WindowSplitController: NSSplitViewController {
    static let panelWidthKey = "panelSidebarWidth"
    private static let minimumWidth = 220.0
    private static let maximumWidth = 440.0

    private let store: Store
    private let columns: WindowColumns
    private let insets: ColumnInsetController
    private let leading: NSSplitViewItem
    private let trailing: NSSplitViewItem
    private var isTrailing: Bool
    private var showsPanel: Bool
    private var isAnimatingPanel = false
    private var observations: [NSKeyValueObservation] = []
    private var windowToolbar: WindowToolbar?
    private var toolbarObservation: NSKeyValueObservation?

    private var panelItem: NSSplitViewItem { isTrailing ? leading : trailing }
    private var sessionsItem: NSSplitViewItem { isTrailing ? trailing : leading }

    init(store: Store, columns: WindowColumns, isTrailing: Bool, showsPanel: Bool) {
        self.store = store
        self.columns = columns
        self.isTrailing = isTrailing
        self.showsPanel = showsPanel
        let leadingHost = NSHostingController(rootView: LeadingColumn(store: store))
        leadingHost.sizingOptions = []
        leadingHost.view.autoresizingMask = []
        let contentHost = NSHostingController(rootView: ContentColumn(store: store, columns: columns))
        contentHost.sizingOptions = []
        contentHost.safeAreaRegions = []
        let trailingHost = NSHostingController(rootView: TrailingColumn(store: store))
        trailingHost.sizingOptions = []
        trailingHost.view.autoresizingMask = []
        insets = ColumnInsetController(host: contentHost)
        leading = NSSplitViewItem(sidebarWithViewController: SettledColumnController(host: leadingHost))
        trailing = NSSplitViewItem(inspectorWithViewController: SettledColumnController(host: trailingHost))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let content = NSSplitViewItem(viewController: insets)
        content.automaticallyAdjustsSafeAreaInsets = true
        for item in [leading, trailing] {
            item.minimumThickness = Self.minimumWidth
            item.maximumThickness = Self.maximumWidth
            item.viewController.view.frame.size.width = storedWidth(of: item)
        }
        leading.isCollapsed = !(isTrailing ? showsPanel : columns.showsSessions)
        trailing.isCollapsed = !(isTrailing ? columns.showsSessions : showsPanel)
        splitViewItems = [leading, content, trailing]
        observations = [leading, trailing].map { item in
            let isLeading = item === leading
            return item.observe(\.isCollapsed) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }

                    self.collapseChanged(isLeading ? self.leading : self.trailing)
                }
            }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installToolbar()
    }

    // SwiftUI owns the scene window, so the toolbar goes back if anything replaces it.
    private func installToolbar() {
        guard let window = view.window else { return }

        let toolbar = windowToolbar ?? WindowToolbar(store: store, columns: columns, splitView: splitView, isTrailing: isTrailing)
        windowToolbar = toolbar
        toolbar.isPanelCollapsed = panelItem.isCollapsed
        if window.toolbar !== toolbar.toolbar { window.toolbar = toolbar.toolbar }
        toolbarObservation = window.observe(\.toolbar) { [weak self] _, _ in
            DispatchQueue.main.async { self?.installToolbar() }
        }
    }

    func update(isTrailing: Bool, showsPanel: Bool) {
        if isTrailing != self.isTrailing {
            self.isTrailing = isTrailing
            windowToolbar = nil
            installToolbar()
            self.showsPanel = showsPanel
            columns.showsSessions = !isTrailing || UserDefaults.standard.object(forKey: "showsTrailingSidebar") as? Bool ?? true
            leading.isCollapsed = !(isTrailing ? showsPanel : columns.showsSessions)
            trailing.isCollapsed = !(isTrailing ? columns.showsSessions : showsPanel)
            return
        }
        guard showsPanel != self.showsPanel else { return }

        self.showsPanel = showsPanel
        setCollapsed(panelItem, !showsPanel)
    }

    func toggleSessions() {
        setSessions(!columns.showsSessions)
        setCollapsed(sessionsItem, !columns.showsSessions)
    }

    private func setSessions(_ isShown: Bool) {
        columns.showsSessions = isShown
        if isTrailing { UserDefaults.standard.set(isShown, forKey: "showsTrailingSidebar") }
    }

    // A shown inspector covers the content at once, so it resizes once, together with the diff the same toggle opens.
    private func setCollapsed(_ item: NSSplitViewItem, _ isCollapsed: Bool) {
        if isCollapsed {
            insets.set(edge: item === leading ? .minX : .maxX, to: 0)
        } else if item === trailing {
            insets.set(edge: .maxX, to: storedWidth(of: item))
        }
        let isPanel = item === panelItem
        if isPanel {
            isAnimatingPanel = true
            if !isCollapsed { windowToolbar?.isPanelCollapsed = false }
        }
        NSAnimationContext.runAnimationGroup { _ in
            item.animator().isCollapsed = isCollapsed
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, isPanel else { return }

                self.isAnimatingPanel = false
                self.windowToolbar?.isPanelCollapsed = self.panelItem.isCollapsed
            }
        }
    }

    // A divider dragged shut or a menu's toggleSidebar: collapses the item directly, so the store follows it.
    private func collapseChanged(_ item: NSSplitViewItem) {
        let isShown = !item.isCollapsed
        guard item === panelItem else {
            if isShown != columns.showsSessions { setSessions(isShown) }
            return
        }

        if !isAnimatingPanel { windowToolbar?.isPanelCollapsed = !isShown }
        guard isShown != showsPanel else { return }

        showsPanel = isShown
        if !isShown {
            store.hideSessionPanel()
        } else if UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey), store.shownPane != .browser, !store.isHarborShown {
            store.showsReviewPanel = true
        } else {
            showsPanel = false
            DispatchQueue.main.async { [weak self] in self?.panelItem.isCollapsed = true }
        }
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        insets.settleLater()
        guard NSEvent.pressedMouseButtons & 1 != 0, view.window?.inLiveResize != true else { return }

        for item in [leading, trailing] where !item.isCollapsed {
            let width = item.viewController.view.frame.width
            guard width >= Self.minimumWidth, abs(width - storedWidth(of: item)) >= 0.5 else { continue }

            if store.persistsTabs { UserDefaults.standard.set(width, forKey: widthKey(of: item)) }
            if item === panelItem { columns.panelWidth = width.rounded() }
        }
    }

    private func widthKey(of item: NSSplitViewItem) -> String {
        if item === panelItem { return Self.panelWidthKey }
        return isTrailing ? "trailingSidebarWidth" : "leadingSidebarWidth"
    }

    private func storedWidth(of item: NSSplitViewItem) -> Double {
        if item === panelItem { return columns.panelWidth }
        return UserDefaults.standard.object(forKey: widthKey(of: item)) as? Double ?? (isTrailing ? 300 : Snapshot.sidebarWidth)
    }
}

// The content spans the window under the floating columns, so it is inset by hand once per toggle instead of every frame of the slide.
private final class ColumnInsetController: NSViewController {
    private let host: NSViewController
    private var horizontal: (minX: CGFloat, maxX: CGFloat)?
    private var settleTask: Task<Void, Never>?

    init(host: NSViewController) {
        self.host = host
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(host)
        host.view.autoresizingMask = []
        view.addSubview(host.view)
    }

    func set(edge: NSRectEdge, to inset: CGFloat) {
        let current = horizontal ?? (view.safeAreaInsets.left, view.safeAreaInsets.right)
        horizontal = edge == .minX ? (inset, current.maxX) : (current.minX, inset)
        view.needsLayout = true
    }

    func settleLater() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            guard await (try? Task.sleep(for: SettleTask.delay)) != nil, let self else { return }

            horizontal = (view.safeAreaInsets.left, view.safeAreaInsets.right)
            view.needsLayout = true
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let safeArea = view.safeAreaInsets
        let inset = horizontal ?? (safeArea.left, safeArea.right)
        horizontal = inset
        let frame = NSRect(x: inset.minX, y: 0, width: max(0, view.bounds.width - inset.minX - inset.maxX), height: max(0, view.bounds.height - safeArea.top))
        if host.view.frame != frame { host.view.frame = frame }
    }
}

// A column's SwiftUI content keeps its settled width while the column slides, so it lays out once per toggle.
private final class SettledColumnController: NSViewController {
    private static let minimumWidth = 220.0

    private let host: NSViewController
    private var settledWidth: CGFloat?
    private var settleTask: Task<Void, Never>?

    init(host: NSViewController) {
        self.host = host
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func loadView() {
        view = NSView()
        view.clipsToBounds = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(host)
        view.addSubview(host.view)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = view.bounds.width
        let isLive = NSEvent.pressedMouseButtons & 1 != 0 || view.window?.inLiveResize == true
        if width >= Self.minimumWidth, settledWidth != width {
            settleTask?.cancel()
            if settledWidth == nil || isLive {
                settledWidth = width
            } else {
                settleTask = Task { [weak self] in
                    guard await (try? Task.sleep(for: SettleTask.delay)) != nil, let self else { return }

                    settledWidth = max(view.bounds.width, Self.minimumWidth)
                    view.needsLayout = true
                }
            }
        }
        let shown = settledWidth ?? max(width, Self.minimumWidth)
        let frame = NSRect(x: 0, y: 0, width: shown, height: view.bounds.height)
        if host.view.frame != frame { host.view.frame = frame }
    }
}

private struct LeadingColumn: View {
    let store: Store
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left

    var body: some View {
        Group {
            if sidebarPosition == .right {
                SessionPanel()
                    .hotReloadable()
            } else {
                Sidebar()
                    .hotReloadable()
            }
        }
        .modifier(ColumnChrome(store: store))
    }
}

private struct TrailingColumn: View {
    let store: Store
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left

    var body: some View {
        Group {
            if sidebarPosition == .right {
                Sidebar()
                    .hotReloadable()
                    .listStyle(.sidebar)
            } else {
                SessionPanel()
                    .hotReloadable()
            }
        }
        .modifier(ColumnChrome(store: store))
        .background(ScrollPocketSeparatorRemover())
    }
}

private struct ColumnChrome: ViewModifier {
    let store: Store
    @AppStorage(WindowBackdrop.transparencyKey) private var windowTransparency = 0.0
    @AppStorage(WindowBackdrop.backgroundKey) private var windowBackground = WindowBackground.theme
    @AppStorage(WindowBackdrop.matchesSidebarKey) private var matchesSidebarBackground = false

    func body(content: Content) -> some View {
        let fill = matchesSidebarBackground && windowBackground != .glass ? store.theme.background?.opacity(1 - min(windowTransparency, WindowBackdrop.maxTransparency)) : nil
        content
            .glassSidebarTint(fill: fill)
            .environment(store)
            .environment(\.openURL, store.linkOpeningAction)
            .environment(\.ghosttyTheme, store.theme)
    }
}

private struct ContentColumn: View {
    let store: Store
    let columns: WindowColumns
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @AppStorage(GeneralSettings.terminalBelowKey) private var isTerminalBelow = false
    @State private var hasShownItems = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let showsItems = store.sidebarSegment.itemKind != nil
        let browserURL = store.shownPane == .browser ? store.browser.shownTab?.url : nil
        PanedSplit(store: store, browserURL: browserURL, isDiffLeading: sidebarPosition == .right, isTerminalBelow: isTerminalBelow, sidebarWidth: columns.panelWidth, isShown: !showsItems)
            .opacity(showsItems ? 0 : 1)
            .allowsHitTesting(!showsItems)
            .accessibilityHidden(showsItems)
            .overlay {
                if showsItems || hasShownItems {
                    ItemsCentre()
                        .hotReloadable()
                        .opacity(showsItems ? 1 : 0)
                        .allowsHitTesting(showsItems)
                        .accessibilityHidden(!showsItems)
                        .disabled(!showsItems)
                }
            }
            .onChange(of: showsItems, initial: true) {
                if showsItems { hasShownItems = true }
            }
            .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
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
            .environment(store)
            .environment(\.openURL, store.linkOpeningAction)
            .environment(\.ghosttyTheme, store.theme)
    }
}
