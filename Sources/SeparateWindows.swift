import AppKit
import BerthUI
import GhosttyTerminal
import SwiftUI

extension Store {
    static let separateWindowsKey = "separateWindows"

    func openInSeparateWindow(_ item: SidebarItem) {
        guard activate(item) else { return }

        let id: Tab.ID? = switch item {
        case let .tab(id): id
        case let .session(id): tab(forSession: id)?.id
        case let .project(id): listedProjects.first { $0.id == id }.flatMap(tab(of:))?.id
        case .task: mainTabID
        }
        guard let tab = tabs.first(where: { $0.id == id && $0.parentTabID == nil }) else { return }

        if let window = separateWindows[tab.id] { return window.show() }

        mainWindowReturnTabID = recentTabIDs.first { recent in recent != tab.id && separateWindows[recent] == nil && tabs.contains { $0.id == recent && $0.parentTabID == nil } }
        let window = SeparateWindow(tab: tab, store: self)
        separateWindows[tab.id] = window
        Task {
            for _ in 0..<50 where tab.terminal.attachedPlatformView?.window != nil {
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard separateWindows[tab.id] === window else { return }

            window.mount()
            window.show()
            if mainTabID == tab.id { focusSelected() }
        }
    }

    func showSeparateWindow(_ id: Tab.ID) {
        separateWindows[id]?.show()
    }

    func returnToMainWindow(_ id: Tab.ID) {
        guard let window = separateWindows[id] else { return }

        let surface = tabs.first { $0.id == id }?.terminal.attachedPlatformView
        window.unmount()
        separateWindows[id] = nil
        if mainTabID == id { focusSelected() }
        Task {
            for _ in 0..<100 where surface?.window == nil {
                try? await Task.sleep(for: .milliseconds(10))
            }
            withExtendedLifetime(surface) {}
        }
    }

    func separateWindowBecameKey(_ id: Tab.ID) {
        guard mainTabID != id else { return }

        if let main = mainTabID, separateWindows[main] == nil { mainWindowReturnTabID = selectedTabID }
        selectedTabID = id
    }

    func mainWindowBecameKey() {
        guard shownPane == nil, let main = mainTabID, separateWindows[main] != nil,
              let back = mainWindowReturnTabID, separateWindows[back] == nil, tabs.contains(where: { $0.id == back })
        else { return }

        activate(.tab(back))
    }

    func closeSeparateWindows() {
        for window in separateWindows.values { window.window.close() }
    }

    func storedSeparateWindow(for tab: Tab) -> (frame: NSRect?, floats: Bool) {
        let stored = tab.sessionID.flatMap { (UserDefaults.standard.dictionary(forKey: Self.separateWindowsKey)?[$0]) as? [String: Any] }
        let frame = (stored?["frame"] as? String).map(NSRectFromString).flatMap { frame in NSScreen.screens.contains { $0.visibleFrame.intersects(frame) } ? frame : nil }
        return (frame, stored?["floats"] as? Bool ?? true)
    }

    func storeSeparateWindow(for tab: Tab, frame: NSRect, floats: Bool) {
        guard persistsTabs, let sessionID = tab.sessionID else { return }

        var stored = UserDefaults.standard.dictionary(forKey: Self.separateWindowsKey) ?? [:]
        stored[sessionID] = ["frame": NSStringFromRect(frame), "floats": floats]
        UserDefaults.standard.set(stored, forKey: Self.separateWindowsKey)
    }
}

final class SeparateTabWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        Snapshot.output == nil ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }
}

@Observable
final class SeparateWindow: NSObject, NSWindowDelegate {
    @ObservationIgnored let window: SeparateTabWindow
    @ObservationIgnored private let tab: Tab
    @ObservationIgnored private weak var store: Store?
    // Holds the tab's terminal view, whose surface owns the shell, while no view hierarchy does.
    @ObservationIgnored private var surface: NSView?

    var floats: Bool {
        didSet {
            applyLevel()
            save()
        }
    }

    init(tab: Tab, store: Store) {
        self.tab = tab
        self.store = store
        surface = tab.terminal.attachedPlatformView
        let stored = store.storedSeparateWindow(for: tab)
        floats = stored.floats
        window = SeparateTabWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.toolbarStyle = .unifiedCompact
        window.identifier = NSUserInterfaceItemIdentifier("separate-\(tab.id.uuidString)")
        window.delegate = self
        if let frame = stored.frame { window.setFrame(frame, display: false) } else { window.center() }
        applyLevel()
    }

    func mount() {
        guard let store else { return }

        let hosting = NSHostingController(rootView: SeparateTabContent(store: store, tab: tab, window: self))
        hosting.sizingOptions = []
        hosting.sceneBridgingOptions = [.title, .toolbars]
        let frame = window.frame
        hosting.view.frame = window.contentRect(forFrameRect: frame)
        window.contentViewController = hosting
        window.setFrame(frame, display: false)
    }

    func unmount() {
        save()
        window.contentViewController = nil
        window.toolbar = nil
        surface = nil
    }

    func show() {
        guard Snapshot.output == nil else {
            window.setFrameOrigin(NSPoint(x: -10_000, y: -12_000))
            return window.orderFrontRegardless()
        }

        window.makeKeyAndOrderFront(nil)
    }

    private func applyLevel() {
        window.level = floats ? .floating : .normal
        window.collectionBehavior = floats ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
    }

    private func save() {
        guard window.contentViewController != nil else { return }

        store?.storeSeparateWindow(for: tab, frame: window.frame, floats: floats)
    }

    func windowWillClose(_: Notification) {
        store?.returnToMainWindow(tab.id)
    }

    func windowDidBecomeKey(_: Notification) {
        store?.separateWindowBecameKey(tab.id)
    }

    func windowDidMove(_: Notification) {
        save()
    }

    func windowDidEndLiveResize(_: Notification) {
        save()
    }
}

private struct SeparateTabContent: View {
    let store: Store
    let tab: Tab
    let window: SeparateWindow
    @State private var isLaidOut = false

    var body: some View {
        ZStack {
            if isLaidOut { TerminalAreaTab(store: store, tab: tab, presentation: store.presentation(of: tab.id)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Mounted one pass late: mounted at once, the Conversation transcript renders only its last rows.
        .task { isLaidOut = true }
        .overlay(alignment: .topTrailing) {
            if store.terminalSearch?.terminal === tab.terminal {
                TerminalFindBar()
                    .padding(12)
            }
        }
        .background(store.theme.background ?? Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: CardBorder.radius, style: .continuous))
        .overlay { CardBorder() }
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
        .background { TabTitle(tab: tab, sessionTitle: store.sessionTitle(of: tab)) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(window.floats ? "Stop Floating on Top" : "Float on Top", systemImage: window.floats ? "pin.fill" : "pin") { window.floats.toggle() }
                    .help(window.floats ? "Stop floating above other windows" : "Float above other windows")
            }
        }
        .environment(store)
        .environment(\.openURL, store.linkOpeningAction)
        .environment(\.ghosttyTheme, store.theme)
        .preferredColorScheme(store.theme.isDark ? .dark : .light)
        .background(WindowChrome(color: store.theme.chrome))
    }
}
