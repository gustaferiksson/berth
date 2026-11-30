import AppKit
import WebKit

extension BrowserExtensions: WKWebExtensionControllerDelegate {
    func webExtensionController(_: WKWebExtensionController, openWindowsFor _: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        windows.values.sorted { $0.key < $1.key }
    }

    func webExtensionController(_: WKWebExtensionController, focusedWindowFor _: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        focusedWindow
    }

    func webExtensionController(_: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for _: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        guard let browser, let key = (configuration.window as? BrowserExtensionWindow)?.key ?? focusedKey ?? browser.sessionKey else {
            completionHandler(nil, BrowserExtensionError("Open a Browser session to create a tab."))
            return
        }

        let tab = browser.open(
            configuration.url, in: key, selects: configuration.shouldBeActive || configuration.shouldAddToSelection,
            pinned: configuration.shouldBePinned, at: configuration.index
        )
        if tab.url != nil { _ = tab.webView }
        completionHandler(tab, nil)
    }

    func webExtensionController(_: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for _: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        guard !configuration.shouldBePrivate else {
            completionHandler(nil, BrowserExtensionError("The Browser pane does not support separate private windows."))
            return
        }
        guard let browser, let key = focusedKey ?? browser.sessionKey else {
            completionHandler(nil, BrowserExtensionError("Open a Browser session to create a tab."))
            return
        }

        let urls: [URL?] = configuration.tabURLs.isEmpty ? [nil] : configuration.tabURLs.map(Optional.some)
        for url in urls {
            let tab = browser.open(url, in: key, selects: configuration.shouldBeFocused)
            if url != nil { _ = tab.webView }
        }
        completionHandler(windows[key], nil)
    }

    func webExtensionController(_: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let browser, let key = focusedKey ?? browser.sessionKey, let url = context.optionsPageURL else {
            completionHandler(BrowserExtensionError("The extension options page is unavailable."))
            return
        }

        let tab = browser.open(url, in: key)
        _ = tab.webView
        completionHandler(nil)
    }

    func performAction(_ context: WKWebExtensionContext, for tab: BrowserTab?, anchoredTo anchor: NSView?) {
        popup?.close()
        popupAnchor = anchor
        context.performAction(for: tab)
    }

    func webExtensionController(_: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        let anchor = popupAnchor?.window != nil ? popupAnchor : browser?.extensionPopupFallback
        popupAnchor = nil
        guard let anchor, anchor.window != nil, let popover = action.popupPopover else {
            action.closePopup()
            completionHandler(BrowserExtensionError("The extension popup is unavailable."))
            return
        }

        popup?.close()
        popup = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        completionHandler(nil)
    }

    func webExtensionController(_: WKWebExtensionController, sendMessage _: Any, toApplicationWithIdentifier _: String?, for _: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        replyHandler(nil, BrowserExtensionError("Native messaging is unavailable."))
    }

    func webExtensionController(_: WKWebExtensionController, connectUsing _: WKWebExtension.MessagePort, for _: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        completionHandler(BrowserExtensionError("Native messaging is unavailable."))
    }
}
