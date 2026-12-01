import AppKit
import WebKit

final class BrowserExtensionWindow: NSObject, WKWebExtensionWindow {
    let key: String
    private weak var browser: BrowserModel?

    init(key: String, browser: BrowserModel) {
        self.key = key
        self.browser = browser
    }

    func tabs(for _: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        browser?.extensions.tabs(in: key) ?? []
    }

    func activeTab(for _: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        browser?.extensions.activeTabs[key]
    }

    func focus(for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        let focused = browser?.focusExtensionWindow(key) == true
        completionHandler(focused ? nil : BrowserExtensionError("The Browser session is unavailable."))
    }
}

struct BrowserExtensionTabPosition {
    let window: BrowserExtensionWindow
    let index: Int
    let pinned: Bool
}

extension BrowserExtensions {
    static let placeholderKey = ""

    var focusedWindow: BrowserExtensionWindow? {
        (focusedKey ?? browser?.sessionKey).flatMap { windows[$0] } ?? windows.min { $0.key < $1.key }?.value
    }

    func tabs(in key: String) -> [BrowserTab] {
        tabPositions.filter { $0.value.window.key == key }.sorted { $0.value.index < $1.value.index }.map(\.key)
    }

    func updateWindows(opening: String? = nil, closing: String? = nil, focus: String?? = nil, in browser: BrowserModel) {
        let nextFocus = focus ?? (focusedKey == closing ? nil : focusedKey)
        let sessionKey = opening ?? nextFocus ?? browser.sessionKey.flatMap { $0 == closing ? nil : $0 }
        let closingKeys = [closing, sessionKey == nil ? nil : Self.placeholderKey].compactMap(\.self)
        let removed = closingKeys.compactMap { windows.removeValue(forKey: $0) }
        var opened: [BrowserExtensionWindow] = []
        for key in [sessionKey ?? (windows.isEmpty ? Self.placeholderKey : nil)].compactMap(\.self) where windows[key] == nil {
            let window = BrowserExtensionWindow(key: key, browser: browser)
            windows[key] = window
            opened.append(window)
        }
        focusedKey = nextFocus
        let pinnedKey = [nextFocus, browser.sessionKey].compactMap(\.self).first { windows[$0] != nil } ?? announcedFocus.flatMap { windows[$0.key]?.key } ?? windows.keys.min()
        let oldPositions = tabPositions
        let oldActive = activeTabs
        tabPositions.removeAll()
        activeTabs.removeAll()

        for (key, window) in windows {
            let pinned = pinnedKey == key ? browser.pinned : []
            let tabs = pinned + browser.tabs(in: key)
            for (index, tab) in tabs.enumerated() {
                tabPositions[tab] = BrowserExtensionTabPosition(window: window, index: index, pinned: index < pinned.count)
            }
            if let selected = browser.selectedTab(in: key), tabPositions[selected]?.window === window {
                activeTabs[key] = selected
            } else {
                activeTabs[key] = tabs.last
            }
        }

        for (tab, position) in oldPositions where tabPositions[tab] == nil {
            controller.didCloseTab(tab, windowIsClosing: removed.contains { $0 === position.window })
        }
        for window in removed { controller.didCloseWindow(window) }
        for window in opened { controller.didOpenWindow(window) }
        for (tab, position) in tabPositions {
            guard let previous = oldPositions[tab] else {
                controller.didOpenTab(tab)
                continue
            }

            if previous.index != position.index || previous.window !== position.window {
                controller.didMoveTab(tab, from: previous.index, in: previous.window)
            }
            if previous.pinned != position.pinned { controller.didChangeTabProperties(.pinned, for: tab) }
        }
        for (key, tab) in activeTabs where tab !== oldActive[key] {
            let previous = oldActive[key]
            if let previous, tabPositions[previous]?.window.key == key { controller.didDeselectTabs([previous]) }
            controller.didSelectTabs([tab])
            controller.didActivateTab(tab, previousActiveTab: previous)
        }
        if announcedFocus !== focusedWindow {
            announcedFocus = focusedWindow
            controller.didFocusWindow(focusedWindow)
        }
    }

    func change(_ properties: WKWebExtension.TabChangedProperties, for tab: BrowserTab) {
        if tabPositions[tab] != nil { controller.didChangeTabProperties(properties, for: tab) }
    }
}

extension BrowserTab: WKWebExtensionTab {
    private var extensionPosition: BrowserExtensionTabPosition? { browser.extensions.tabPositions[self] }

    func window(for _: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { extensionPosition?.window }
    func indexInWindow(for _: WKWebExtensionContext) -> Int { extensionPosition?.index ?? NSNotFound }
    func url(for _: WKWebExtensionContext) -> URL? { url }
    func title(for _: WKWebExtensionContext) -> String? { displayTitle }
    func webView(for _: WKWebExtensionContext) -> WKWebView? { loadedWebView }
    func isLoadingComplete(for _: WKWebExtensionContext) -> Bool { !isLoading && !isNavigating }
    func isPinned(for _: WKWebExtensionContext) -> Bool { extensionPosition?.pinned == true }

    func isSelected(for _: WKWebExtensionContext) -> Bool {
        extensionPosition.map { browser.extensions.activeTabs[$0.window.key] === self } ?? false
    }

    func activate(for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let key = extensionPosition?.window.key else {
            completionHandler(BrowserExtensionError("The Browser tab is unavailable."))
            return
        }

        browser.select(self, in: key)
        completionHandler(nil)
    }

    func setSelected(_ selected: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if selected {
            activate(for: context, completionHandler: completionHandler)
        } else if isSelected(for: context) {
            completionHandler(BrowserExtensionError("The Browser pane keeps one tab selected."))
        } else {
            completionHandler(nil)
        }
    }

    func setPinned(_ pinned: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let key = extensionPosition?.window.key else {
            completionHandler(BrowserExtensionError("The Browser tab is unavailable."))
            return
        }

        if pinned != isPinned(for: context) {
            if pinned { browser.pin(self) } else { browser.unpin(self, into: key) }
        }
        completionHandler(nil)
    }

    func close(for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let key = extensionPosition?.window.key { browser.close(self, in: key) }
        completionHandler(nil)
    }

    func reload(fromOrigin: Bool, for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if fromOrigin { loadedWebView?.reloadFromOrigin() } else { reload() }
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        load(url)
        completionHandler(nil)
    }

    func goBack(for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        loadedWebView?.goBack()
        completionHandler(nil)
    }

    func goForward(for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        loadedWebView?.goForward()
        completionHandler(nil)
    }
}
