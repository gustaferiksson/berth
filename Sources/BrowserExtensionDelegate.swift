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

    func webExtensionController(_: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier identifier: String?, for context: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        if identifier == BrowserExtensionShims.notificationBridge {
            BrowserExtensionShims.notify(message, from: context.webExtension.displayName)
            replyHandler(nil, nil)
            return
        }

        if let error = safariExtensionNativeMessagingError(for: context) {
            replyHandler(nil, error)
            return
        }

        let host: NativeMessagingHost
        do {
            host = try launchHost(named: identifier, for: context)
        } catch {
            replyHandler(nil, error)
            return
        }

        let reply = OneShotReply(replyHandler)
        host.onMessage = { data in
            host.stop()
            DispatchQueue.main.async { MainActor.assumeIsolated { reply.send(Self.decode(data), nil) } }
        }
        let contextID = context.uniqueIdentifier
        host.onExit = { [weak self, weak host] status in
            let stderr = host?.stderr ?? ""
            Task { @MainActor in
                self?.nativeHostClosed(identifier, status: status, stderr: stderr, contextID: contextID)
                reply.send(nil, BrowserExtensionError("The native messaging host exited with status \(status)."))
            }
        }
        do {
            try host.send(message)
        } catch {
            host.stop()
            reply.send(nil, error)
        }
    }

    func webExtensionController(_: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let error = safariExtensionNativeMessagingError(for: context) {
            completionHandler(error)
            return
        }

        let host: NativeMessagingHost
        do {
            host = try launchHost(named: port.applicationIdentifier, for: context)
        } catch {
            completionHandler(error)
            return
        }

        let key = ObjectIdentifier(port)
        ports[key] = (port, host)
        host.onMessage = { data in
            #if DEBUG
            print("extension native reply \(data.count) bytes \(String(decoding: data.prefix(240), as: UTF8.self))")
            #endif
            Task { @MainActor in try? await port.sendMessage(Self.decode(data)) }
        }
        let contextID = context.uniqueIdentifier
        host.onExit = { [weak self, weak host] status in
            let stderr = host?.stderr ?? ""
            Task { @MainActor in
                self?.nativeHostClosed(port.applicationIdentifier, status: status, stderr: stderr, contextID: contextID)
                self?.ports[key] = nil
                port.disconnect(throwing: BrowserExtensionError("The native messaging host exited with status \(status)."))
            }
        }
        port.messageHandler = { message, _ in
            guard let message else { return }

            #if DEBUG
            print("extension native send \((message as? [String: Any])?.keys.sorted().joined(separator: ",") ?? "\(type(of: message))")")
            #endif

            try? host.send(message)
        }
        port.disconnectHandler = { [weak self] _ in
            host.stop()
            self?.ports[key] = nil
        }
        completionHandler(nil)
    }

    private static func decode(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private func launchHost(named name: String?, for context: WKWebExtensionContext) throws -> NativeMessagingHost {
        guard let name, let found = NativeHostManifest.find(named: name, extraDirectories: nativeHostDirectories) else {
            throw BrowserExtensionError("No native messaging host named \(name ?? "default") is installed.")
        }

        let chromeID = chromeID(for: context)
        let origin = "chrome-extension://\(chromeID ?? context.uniqueIdentifier)/"
        if chromeID != nil, found.manifest.allowedOrigins?.contains(origin) != true {
            let message = "The native messaging host \(name) does not allow \(origin)."
            setNativeError(message, contextID: context.uniqueIdentifier)
            throw BrowserExtensionError(message)
        }
        #if DEBUG
        print("extension native launch \(name) origin \(origin)")
        #endif
        return try NativeMessagingHost(executable: URL(filePath: found.manifest.path), origin: origin)
    }
}

@MainActor
private final class OneShotReply {
    private let handler: (Any?, (any Error)?) -> Void
    private var done = false

    init(_ handler: @escaping (Any?, (any Error)?) -> Void) {
        self.handler = handler
    }

    func send(_ message: Any?, _ error: (any Error)?) {
        guard !done else { return }

        done = true
        handler(message, error)
    }
}
