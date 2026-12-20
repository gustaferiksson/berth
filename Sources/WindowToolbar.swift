import AppKit
import BerthCore
import BerthUI
import SwiftUI

private extension NSToolbarItem.Identifier {
    static let leadingColumnToggle = Self("leading-column-toggle")
    static let conversation = Self("conversation")
    static let reviewRequests = Self("review-requests")
    static let sessionContext = Self("session-context")
    static let panelToggle = Self("panel-toggle")
    static let modeSwitcher = Self("session-mode-switcher")
    static let contentModeSwitcher = Self("content-mode-switcher")
    static let contentSessionsToggle = Self("content-sessions-toggle")
    static let sessionsToggle = Self("sessions-toggle")
}

// AppKit hides every item after the inspector separator while the inspector is collapsed and shows them only once it has expanded, so the switcher and the right sessions toggle each have a twin before the separator.
@MainActor
final class WindowToolbar: NSObject, NSToolbarDelegate {
    let toolbar: NSToolbar
    private let store: Store
    private let columns: WindowColumns
    private let isTrailing: Bool
    private weak var splitView: NSSplitView?
    private var items: [NSToolbarItem.Identifier: NSToolbarItem] = [:]
    private var defaultsObserver: (any NSObjectProtocol)?
    var isPanelCollapsed = false {
        didSet { if isPanelCollapsed != oldValue { apply() } }
    }

    init(store: Store, columns: WindowColumns, splitView: NSSplitView, isTrailing: Bool) {
        self.store = store
        self.columns = columns
        self.splitView = splitView
        self.isTrailing = isTrailing
        toolbar = NSToolbar(identifier: isTrailing ? "windowColumnsTrailing" : "windowColumns")
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        observe()
    }

    private var identifiers: [NSToolbarItem.Identifier] {
        if isTrailing {
            return [.leadingColumnToggle, .sidebarTrackingSeparator, .modeSwitcher, .flexibleSpace, .reviewRequests, .space, .sessionContext, .conversation, .contentSessionsToggle, .inspectorTrackingSeparator, .flexibleSpace, .sessionsToggle]
        }
        return [.leadingColumnToggle, .sidebarTrackingSeparator, .conversation, .flexibleSpace, .reviewRequests, .space, .sessionContext, .space, .panelToggle, .contentModeSwitcher, .inspectorTrackingSeparator, .flexibleSpace, .modeSwitcher]
    }

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        identifiers
    }

    func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        identifiers
    }

    func toolbar(_: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar _: Bool) -> NSToolbarItem? {
        let item: NSToolbarItem
        switch identifier {
        case .sidebarTrackingSeparator, .inspectorTrackingSeparator:
            guard let splitView else { return nil }

            return NSTrackingSeparatorToolbarItem(identifier: identifier, splitView: splitView, dividerIndex: identifier == .sidebarTrackingSeparator ? 0 : 1)

        case .sessionContext:
            item = NSToolbarItem(itemIdentifier: identifier)
            let context = NSHostingView(rootView: SelectedContextButton().buttonStyle(.borderless).padding(.horizontal, 11).frame(minHeight: 36).environment(store).environment(\.ghosttyTheme, store.theme))
            context.sizingOptions = [.intrinsicContentSize]
            item.view = context
            item.label = "Context"

        case .modeSwitcher, .contentModeSwitcher:
            item = NSToolbarItem(itemIdentifier: identifier)
            let switcher = NSHostingView(rootView: ToolbarModeSwitcher(store: store))
            switcher.sizingOptions = [.intrinsicContentSize]
            item.view = switcher
            item.label = "Pane"
            item.isNavigational = isTrailing

        case .reviewRequests:
            item = button(identifier, action: #selector(showReviewRequests))
            item.image = NSImage(named: Octicon.pullRequest.assetName())

        case .conversation:
            item = button(identifier, action: #selector(toggleConversation))
            item.isNavigational = !isTrailing

        case .leadingColumnToggle:
            item = button(identifier, action: isTrailing ? #selector(toggleChanges) : #selector(toggleSessions))
            item.isNavigational = true

        case .panelToggle:
            item = button(identifier, action: #selector(toggleChanges))

        case .sessionsToggle, .contentSessionsToggle:
            item = button(identifier, action: #selector(toggleSessions))

        default:
            return nil
        }
        items[identifier] = item
        DispatchQueue.main.async { [weak self] in self?.apply() }
        return item
    }

    private func button(_ identifier: NSToolbarItem.Identifier, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    private func observe() {
        withObservationTracking { apply() } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func apply() {
        let showsItems = store.sidebarSegment.itemKind != nil
        let isReviewEnabled = UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey)
        let sessions = columns.showsSessions ? "Hide Sidebar" : "Show Sidebar"
        let changes = AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges
        let conversation = store.selectedConversationIsVisible ? AppAction.showTerminal : .showConversation
        let reviewRequests = store.inbox?.count { $0.role == .reviewRequested } ?? 0
        let showsSessionToolbar = store.showsSessionToolbar
        let showsContext = !showsItems && showsSessionToolbar && store.selectedSessionID != nil && !store.selectedStatusBarIsReachable
        let canShowConversation = store.canShowConversation
        if isTrailing {
            update(.leadingColumnToggle, symbol: "sidebar.left", title: changes.title, help: "\(changes.title) (⇧⌘R)", isHidden: !isReviewEnabled)
            update(.sessionsToggle, symbol: "sidebar.right", title: sessions, help: sessions, isHidden: !columns.showsSessions)
            update(.contentSessionsToggle, symbol: "sidebar.right", title: sessions, help: sessions, isHidden: columns.showsSessions)
        } else {
            update(.leadingColumnToggle, symbol: "sidebar.left", title: sessions, help: sessions, isHidden: false)
            update(.panelToggle, symbol: "sidebar.right", title: changes.title, help: "\(changes.title) (⇧⌘R)", isHidden: !isReviewEnabled || showsItems || showsSessionToolbar)
        }
        update(.conversation, symbol: conversation.symbol, title: conversation.title, help: "\(conversation.title) (⌥⌘J)", isHidden: showsItems || !canShowConversation)
        let requests = String(AttributedString(localized: "^[\(reviewRequests) pull request](inflect: true) to review").characters)
        update(.reviewRequests, symbol: nil, title: requests, help: String(AttributedString(localized: "^[\(reviewRequests) pull request](inflect: true) waiting for your review").characters), isHidden: reviewRequests == 0)
        if let item = items[.reviewRequests], reviewRequests > 0, item.badge != .count(reviewRequests) { item.badge = .count(reviewRequests) }
        setHidden(items[.sessionContext], !showsContext)
        setHidden(items[.modeSwitcher], showsItems || !showsSessionToolbar)
        setHidden(items[.contentModeSwitcher], showsItems || !showsSessionToolbar || !isPanelCollapsed)
        for (previous, item) in zip(toolbar.items, toolbar.items.dropFirst()) where item.itemIdentifier == .space {
            setHidden(item, previous.isHidden)
        }
    }

    private func update(_ identifier: NSToolbarItem.Identifier, symbol: String?, title: String, help: String, isHidden: Bool) {
        guard let item = items[identifier] else { return }

        if let symbol, item.image?.accessibilityDescription != title || item.label != title {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        }
        if item.label != title { item.label = title }
        if item.toolTip != help { item.toolTip = help }
        setHidden(item, isHidden)
    }

    private func setHidden(_ item: NSToolbarItem?, _ isHidden: Bool) {
        guard let item, item.isHidden != isHidden else { return }

        item.isHidden = isHidden
    }

    @objc private func toggleSessions() {
        columns.controller?.toggleSessions()
    }

    @objc private func toggleChanges() {
        (AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges).perform(on: store)
    }

    @objc private func toggleConversation() {
        (store.selectedConversationIsVisible ? AppAction.showTerminal : .showConversation).perform(on: store)
    }

    @objc private func showReviewRequests() {
        store.launcherRole = .reviewRequested
        store.launcherMode = .pullRequests
    }
}

private struct ToolbarModeSwitcher: View {
    let store: Store
    @AppStorage(GeneralSettings.reviewKey) private var isReviewEnabled = false
    @AppStorage(SimulatorSettings.enabledKey) private var isSimulatorEnabled = false

    var body: some View {
        ModeSwitcher(store: store, isReviewEnabled: isReviewEnabled, isSimulatorEnabled: isSimulatorEnabled)
    }
}
