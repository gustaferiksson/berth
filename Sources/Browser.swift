import AppKit
import BerthCore
import BerthUI
import Dispatch
import os
import SwiftUI
import WebKit

enum BrowserSearch: String, CaseIterable {
    case duckDuckGo, google, bing, kagi, startpage

    var title: String {
        [.duckDuckGo: "DuckDuckGo", .google: "Google", .bing: "Bing", .kagi: "Kagi", .startpage: "Startpage"][self] ?? rawValue
    }

    var template: String {
        let templates: [Self: String] = [
            .duckDuckGo: "https://duckduckgo.com/?q=%s",
            .google: "https://www.google.com/search?q=%s",
            .bing: "https://www.bing.com/search?q=%s",
            .kagi: "https://kagi.com/search?q=%s",
            .startpage: "https://www.startpage.com/do/search?q=%s",
        ]
        return templates[self] ?? templates[.duckDuckGo] ?? ""
    }
}

enum BrowserAppearance: String, CaseIterable {
    case auto, light, dark

    var title: String {
        [.auto: "Auto", .light: "Light", .dark: "Dark"][self] ?? rawValue
    }

    var appearance: NSAppearance? {
        let systemIsDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let named: [Self: NSAppearance.Name] = [.auto: systemIsDark ? .darkAqua : .aqua, .light: .aqua, .dark: .darkAqua]
        return named[self].flatMap { NSAppearance(named: $0) }
    }
}

struct BrowserLoadError {
    let symbol: String
    let title: String
    let explanation: String
    let url: URL

    static func describe(_ error: NSError, url: URL) -> Self {
        let code = error.domain == NSURLErrorDomain ? URLError.Code(rawValue: error.code) : nil
        let details: (symbol: String, title: String, explanation: String) = switch code {
        case .cannotFindHost, .dnsLookupFailed:
            ("globe", "Can't Find the Server", "The server at \(url.host(percentEncoded: false) ?? "this address") couldn't be found.")
        case .notConnectedToInternet, .networkConnectionLost:
            ("wifi.slash", "No Internet Connection", "Check your internet connection and reload the page.")
        case .cannotConnectToHost:
            ("exclamationmark.circle", "Can't Connect to the Server", "The server isn't accepting connections.")
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
            ("lock.slash", "Secure Connection Failed", "A secure connection to the server couldn't be established.")
        case .timedOut:
            ("clock", "Connection Timed Out", "The server took too long to respond.")
        default:
            ("exclamationmark.triangle", "Can't Open the Page", error.localizedDescription)
        }
        return Self(symbol: details.symbol, title: details.title, explanation: details.explanation, url: url)
    }

    static func describe(_ connection: MachineConnection?, url: URL) -> Self {
        let explanation = if let connection {
            switch connection.state {
            case .connected where !connection.tunnel.isConnected: "Update Berth on \(connection.machine.name) to open its pages here."
            case .connected: "The server on \(connection.machine.name) isn't accepting connections."
            default: "\(connection.machine.name) isn't connected."
            }
        } else {
            "This page is on a Mac that was removed from Berth."
        }
        return Self(symbol: "exclamationmark.circle", title: "Can't Connect to the Server", explanation: explanation, url: url)
    }
}

@Observable
final class BrowserTab: NSObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let showInspectorSelector = NSSelectorFromString("show")

    let id = UUID()
    /// Set for a tab of a session on another Mac, whose localhost is that Mac.
    let elsewhere: LoopbackRewrite?
    var url: URL? {
        didSet { if url != oldValue { browser.extensions.change(.URL, for: self) } }
    }

    var lockedURL: URL?
    var title: String {
        didSet { if title != oldValue { browser.extensions.change(.title, for: self) } }
    }

    var favicon: NSImage?
    private(set) var loadError: BrowserLoadError?
    var isLoading = false {
        didSet { if isLoading != oldValue { browser.extensions.change(.loading, for: self) } }
    }

    var progress = 0.0
    var canGoBack = false
    var find: BrowserFind?
    var canGoForward = false
    var isDrivenByAgent = false {
        didSet { loadedWebView?.setAgentDriven(isDrivenByAgent) }
    }

    @ObservationIgnored var focusesBlankAddress = true
    @ObservationIgnored var needsPageFocus = false
    @ObservationIgnored private var agentInteractions: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private(set) var loadedWebView: BrowserPageWebView?
    @ObservationIgnored var isTakingScreenshot = false
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let agentNavigations = NSHashTable<WKNavigation>.weakObjects()
    @ObservationIgnored private var opensFromAgent: Bool
    @ObservationIgnored private var historyVisit: (navigation: WKNavigation?, url: URL)?

    @ObservationIgnored private var pendingNavigation: WKNavigation? {
        didSet {
            if let pendingNavigation, isDrivenByAgent || !agentInteractions.isEmpty {
                agentNavigations.add(pendingNavigation)
            }
        }
    }

    @ObservationIgnored private(set) var navigationSequence = 0
    @ObservationIgnored private var navigationWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var consoleEntries: [ControlConsoleEntry] = []
    @ObservationIgnored private var consoleSequence = 0
    @ObservationIgnored unowned let browser: BrowserModel

    var backHistory: [WKBackForwardListItem] {
        loadedWebView?.backForwardList.backList ?? []
    }

    var forwardHistory: [WKBackForwardListItem] {
        loadedWebView?.backForwardList.forwardList ?? []
    }

    var isHandlingAgentInteraction: Bool {
        guard isDrivenByAgent, let view = loadedWebView else { return false }

        return agentInteractions[ObjectIdentifier(view)] != nil || !view.hasWindowFocus
    }

    func beginAgentInteraction(in view: WKWebView) {
        agentInteractions[ObjectIdentifier(view), default: 0] += 1
    }

    func endAgentInteraction(in view: WKWebView) {
        let id = ObjectIdentifier(view)
        if agentInteractions[id] == 1 {
            agentInteractions[id] = nil
        } else {
            agentInteractions[id, default: 0] -= 1
        }
    }

    init(url: URL?, title: String = "", lockedURL: URL? = nil, machine: Machine.ID?, browser: BrowserModel, fromAgent: Bool = false) {
        elsewhere = machine.map(LoopbackRewrite.init)
        self.url = url
        self.title = title
        self.lockedURL = lockedURL
        self.browser = browser
        opensFromAgent = fromAgent
        super.init()
        isDrivenByAgent = fromAgent
    }

    var isLocked: Bool { lockedURL != nil }

    var isTunnelled: Bool { elsewhere != nil && url.map(LoopbackURL.allows) == true }

    func original(_ url: URL) -> URL {
        elsewhere?.original(url) ?? url
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host(percentEncoded: false) ?? url?.lastPathComponent ?? "New Tab"
    }

    var webView: BrowserPageWebView {
        if let loadedWebView { return loadedWebView }

        let configuration = browser.configuration()
        installUserScripts(in: configuration.userContentController)
        configuration.userContentController.add(self, name: Self.consoleBridge)
        let view = BrowserPageWebView(frame: .zero, configuration: configuration)
        view.setAgentDriven(isDrivenByAgent)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.appearance = BrowserAppearance(rawValue: UserDefaults.standard.string(forKey: BrowserModel.appearanceKey) ?? "")?.appearance
        view.isInspectable = true
        observations = [
            view.observe(\.title) { [weak self] view, _ in MainActor.assumeIsolated { if let title = view.title, !title.isEmpty { self?.title = title } } },
            view.observe(\.url, options: [.old]) { [weak self] view, change in
                let previousURL = change.oldValue ?? nil
                MainActor.assumeIsolated {
                    guard let self, let url = view.url.map(self.original) else { return }
                    guard let lockedURL = self.lockedURL, !view.isLoading, let previousURL = previousURL.map(self.original),
                          PageLock.isSamePage(previousURL, lockedURL), !PageLock.isSamePage(url, lockedURL)
                    else {
                        self.url = url
                        return
                    }

                    self.browser.openFromPage(url, opener: self, selects: true)
                    if let previousItem = view.backForwardList.backItem, PageLock.isSamePage(self.original(previousItem.url), lockedURL) {
                        view.goBack()
                    } else {
                        self.pendingNavigation = self.start(lockedURL, in: view)
                    }
                }
            },
            view.observe(\.estimatedProgress) { [weak self] view, _ in MainActor.assumeIsolated { self?.progress = view.estimatedProgress } },
            view.observe(\.isLoading) { [weak self] view, _ in MainActor.assumeIsolated { self?.isLoading = view.isLoading } },
            view.observe(\.canGoBack) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            view.observe(\.canGoForward) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
        ]
        loadedWebView = view
        if let url, browser.mayLoad {
            pendingNavigation = start(url, in: view)
            if opensFromAgent, let pendingNavigation { agentNavigations.add(pendingNavigation) }
            opensFromAgent = false
        }
        return view
    }

    var webInspector: NSObject? {
        let selector = NSSelectorFromString("_inspector")
        guard let view = loadedWebView, view.responds(to: selector),
              let inspector = view.perform(selector)?.takeUnretainedValue() as? NSObject,
              inspector.responds(to: Self.showInspectorSelector)
        else { return nil }

        return inspector
    }

    var canShowInspector: Bool {
        UserDefaults.standard.bool(forKey: BrowserModel.developerToolsKey) && webInspector != nil
    }

    @discardableResult
    func showInspector() -> Bool {
        guard UserDefaults.standard.bool(forKey: BrowserModel.developerToolsKey), let webInspector else { return false }

        webInspector.perform(Self.showInspectorSelector)
        return true
    }

    private func installUserScripts(in controller: WKUserContentController) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: Self.consoleScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let elsewhere { controller.addUserScript(WKUserScript(source: elsewhere.webSocketScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)) }
        let source = Self.scrollerScript + "(\(browser.scrollerStyle.isLegacy));"
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.scrollerWorld))
    }

    func updateScrollerStyle(reinstallScripts: Bool = true) {
        guard let view = loadedWebView else { return }

        if reinstallScripts {
            installUserScripts(in: view.configuration.userContentController)
            if #available(macOS 27.0, *) { view.superview?.invalidateCornerConfiguration() }
        }
        let source = "globalThis.berthSetLegacyScrollbars?.(\(browser.scrollerStyle.isLegacy))"
        view.evaluateJavaScript(source, in: nil, in: Self.scrollerWorld, completionHandler: nil)
    }

    private func start(_ url: URL, in view: WKWebView) -> WKNavigation? {
        if url.isFileURL { return view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
        guard let elsewhere, let target = elsewhere.tunnelled(url) else { return view.load(URLRequest(url: url)) }
        guard browser.openTunnel(to: elsewhere.machine, for: view) else {
            loadError = .describe(browser.connection(to: elsewhere.machine), url: url)
            return nil
        }

        return view.load(URLRequest(url: target))
    }

    func load(_ url: URL) {
        if let lockedURL, let currentURL = loadedWebView?.url.map(original),
           PageLock.isSamePage(currentURL, lockedURL), !PageLock.isSamePage(url, lockedURL) {
            browser.openFromPage(url, opener: self, selects: true)
            return
        }

        self.url = url
        opensFromAgent = false
        guard browser.mayLoad else { return }

        if let loadedWebView {
            pendingNavigation = start(url, in: loadedWebView)
        } else {
            _ = webView
        }
    }

    func reload() {
        guard let loadedWebView else {
            _ = webView
            return
        }

        if let loadError {
            pendingNavigation = start(loadError.url, in: loadedWebView)
        } else {
            pendingNavigation = loadedWebView.reload()
        }
    }

    func unload() {
        observations = []
        loadedWebView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.consoleBridge)
        loadedWebView?.stopLoading()
        loadedWebView?.removeFromSuperview()
        loadedWebView = nil
        loadError = nil
        needsPageFocus = false
        isLoading = false
        progress = 0
        historyVisit = nil
        finishNavigation()
    }

    func leaveMachine() {
        unload()
        if let url { loadError = .describe(nil, url: url) }
    }

    var isNavigating: Bool {
        pendingNavigation != nil || loadedWebView?.isLoading == true
    }

    func waitForNavigation(in view: WKWebView) async {
        guard pendingNavigation != nil || view.isLoading else { return }

        let id = UUID()
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { self?.navigationWaiters.removeValue(forKey: id)?.resume() }
        }
        defer { timeout.cancel() }

        await withCheckedContinuation { navigationWaiters[id] = $0 }
    }

    private func finishNavigation() {
        pendingNavigation = nil
        let waiters = navigationWaiters.values
        navigationWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        if action.shouldPerformDownload { return (.download, preferences) }
        guard let requested = action.request.url, let scheme = requested.scheme?.lowercased() else { return (.allow, preferences) }

        let url = original(requested)
        let isPage = ["http", "https", "file"].contains(scheme)
        if browser.isSnapshot, !["file", "about", "data", "blob"].contains(scheme),
           !browser.allowsSnapshotNetwork, !browser.isExtensionPage(url),
           !(browser.allowsSnapshotErrorHost && isPage && url.host(percentEncoded: false) == BrowserModel.snapshotErrorHost) {
            print("snapshot browser blocked \(url.absoluteString)")
            return (.cancel, preferences)
        }
        let opensInNewTab = action.navigationType == .linkActivated && (action.modifierFlags.contains(.command) || action.buttonNumber == 4)
        if opensInNewTab, isPage {
            browser.openFromPage(url, opener: self, selects: action.modifierFlags.contains(.shift))
            return (.cancel, preferences)
        }
        if isPage, action.targetFrame?.isMainFrame == true, let lockedURL, let currentURL = webView.url.map(original),
           PageLock.isSamePage(currentURL, lockedURL), !PageLock.isSamePage(url, lockedURL) {
            if action.navigationType != .backForward { browser.openFromPage(url, opener: self, selects: true) }
            return (.cancel, preferences)
        }
        if let elsewhere, action.targetFrame?.isMainFrame == true {
            guard elsewhere.tunnelled(requested) == nil else {
                pendingNavigation = start(url, in: webView)
                return (.cancel, preferences)
            }

            elsewhere.allowRedirects(in: preferences)
        }
        if isPage || ["about", "data", "blob", "javascript"].contains(scheme) || browser.isExtensionPage(url) { return (.allow, preferences) }

        if action.navigationType == .linkActivated, !isHandlingAgentInteraction { browser.openOutside(url) }
        return (.cancel, preferences)
    }

    // macOS asks the user for the password of a proxy that no one here answers for.
    func webView(_: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        (elsewhere != nil && challenge.protectionSpace.isProxy() ? .cancelAuthenticationChallenge : .performDefaultHandling, nil)
    }

    func webView(_: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .download
    }

    func webView(_: WKWebView, navigationAction _: WKNavigationAction, didBecome download: WKDownload) {
        browser.track(download)
    }

    func webView(_: WKWebView, navigationResponse _: WKNavigationResponse, didBecome download: WKDownload) {
        browser.track(download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        guard webView === loadedWebView else { return }

        navigationSequence += 1
        pendingNavigation = navigation
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        guard webView === loadedWebView else { return }

        browserFocusLog.info("webview didCommit tab \(self.id.uuidString, privacy: .public)")
        loadError = nil
        historyVisit = nil
        guard !isDrivenByAgent, agentInteractions.isEmpty, !agentNavigations.allObjects.contains(where: { $0 === navigation }),
              let url = webView.url.map(original), WebAddress.allows(url)
        else { return }

        browser.recordVisit(url: url, title: webView.title ?? "")
        historyVisit = (navigation, url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard webView === loadedWebView else { return }

        browserFocusLog.info("webview didFinish tab \(self.id.uuidString, privacy: .public)")
        updateScrollerStyle(reinstallScripts: false)
        if navigation === pendingNavigation { finishNavigation() }
        if let historyVisit, navigation === historyVisit.navigation {
            self.historyVisit = nil
            if !isDrivenByAgent, agentInteractions.isEmpty, let title = webView.title, !title.isEmpty {
                browser.updateHistoryTitle(title, for: historyVisit.url)
            }
        }
        browser.save()
        Task { favicon = await browser.favicon(of: webView, elsewhere: elsewhere) ?? favicon }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        guard webView === loadedWebView else { return }

        if navigation === pendingNavigation { finishNavigation() }
        let failure = error as NSError
        guard failure.domain != NSURLErrorDomain || failure.code != NSURLErrorCancelled else { return }

        recordConsole(level: "error", text: "Navigation failed: \(failure.localizedDescription)")
        guard failure.domain != "WebKitErrorDomain" || failure.code != 102,
              let failingURL = (failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL).map(original) ?? url
        else { return }

        url = failingURL
        // WebKit reports a connection that the SOCKS proxy refused as a bad URL.
        guard let elsewhere, isTunnelled, [NSURLErrorBadURL, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost].contains(failure.code) else {
            loadError = BrowserLoadError.describe(failure, url: failingURL)
            return
        }

        loadError = .describe(browser.connection(to: elsewhere.machine), url: failingURL)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.consoleBridge, message.frameInfo.isMainFrame, message.webView === loadedWebView,
              let body = message.body as? [String: Any], body.count == 2, let level = body["level"] as? String,
              ["log", "info", "warn", "error", "debug"].contains(level), let text = body["text"] as? String
        else { return }

        recordConsole(level: level, text: text)
    }

    func console(since: Int?) -> ControlResponse {
        let start = max(since ?? 0, consoleSequence - consoleEntries.count)
        // A JSON-escaped scalar can occupy six bytes on the control socket.
        let end = start + min(64, max(0, consoleSequence - start))
        let entries = (start..<end).map { consoleEntries[$0 % ControlConsoleEntry.bufferCapacity] }
        return ControlResponse(tab: id.uuidString, console: entries, consoleHasMore: end < consoleSequence ? true : nil)
    }

    private func recordConsole(level: String, text: String) {
        consoleSequence += 1
        let entry = ControlConsoleEntry(sequence: consoleSequence, level: level, text: String(text.unicodeScalars.prefix(2000)), timestamp: .now)
        if consoleEntries.count < ControlConsoleEntry.bufferCapacity {
            consoleEntries.append(entry)
        } else {
            consoleEntries[(consoleSequence - 1) % ControlConsoleEntry.bufferCapacity] = entry
        }
    }

    func webView(_: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
        guard let url = action.request.url else { return nil }

        let isBackground = action.modifierFlags.contains(.command) && !action.modifierFlags.contains(.shift)
        browser.openFromPage(url, opener: self, selects: !isBackground)
        return nil
    }

    private static let scrollerWorld = WKContentWorld.world(name: "Berth Scrollbars")
    private static let scrollerScript = """
    (legacy => {
      const style = document.createElement('style');
      style.id = 'berth-legacy-scrollbars';
      style.textContent = `
        ::-webkit-scrollbar { width: 17px; height: 17px; }
        ::-webkit-scrollbar-track, ::-webkit-scrollbar-corner { background: #fafafa; }
        ::-webkit-scrollbar-track:vertical {
          border-left: 1px solid #e8e8e8;
          margin-block: 0 \(CardBorder.radius)px;
        }
        ::-webkit-scrollbar-track:horizontal { border-top: 1px solid #e8e8e8; }
        ::-webkit-scrollbar-thumb {
          background-color: #c1c1c1;
          border: 3px solid transparent;
          border-radius: 10px;
          background-clip: padding-box;
        }
        ::-webkit-scrollbar-thumb:hover { background-color: #a8a8a8; }
        @media (prefers-color-scheme: dark) {
          ::-webkit-scrollbar-track, ::-webkit-scrollbar-corner { background: #1e1e1e; }
          ::-webkit-scrollbar-track:vertical { border-left-color: #333333; }
          ::-webkit-scrollbar-track:horizontal { border-top-color: #333333; }
          ::-webkit-scrollbar-thumb { background-color: #5a5a5a; }
          ::-webkit-scrollbar-thumb:hover { background-color: #787878; }
        }
      `;
      const apply = () => {
        if (!legacy) return style.remove();
        if (document.documentElement) document.documentElement.append(style);
      };
      globalThis.berthSetLegacyScrollbars = enabled => {
        legacy = enabled;
        apply();
      };
      if (document.documentElement) {
        apply();
        return;
      }
      const observer = new MutationObserver(() => {
        if (!document.documentElement) return;
        observer.disconnect();
        apply();
      });
      observer.observe(document, { childList: true });
    })
    """

    private static let consoleBridge = "berthConsole"
    private static let consoleScript = #"""
    (() => {
      const handler = window.webkit.messageHandlers.berthConsole;
      const post = handler.postMessage.bind(handler);
      const send = (level, text) => {
        try { post({ level, text: text.slice(0, 2000) }); } catch { return; }
      };
      const format = value => {
        try { return value instanceof Error ? String(value) : typeof value === 'object' ? JSON.stringify(value) ?? String(value) : String(value); }
        catch { return '[unprintable]'; }
      };
      for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
        const original = console[level];
        console[level] = function (...args) {
          send(level, args.map(format).join(' '));
          return Reflect.apply(original, this, args);
        };
      }
      window.addEventListener('error', event => {
        if (event instanceof ErrorEvent) send('error', event.message);
      });
      window.addEventListener('unhandledrejection', event => send('error', 'Unhandled promise rejection: ' + format(event.reason)));
      const fetch = window.fetch;
      window.fetch = function (...args) {
        return Reflect.apply(fetch, this, args).then(response => {
          if (response.status >= 400) send('error', 'Fetch HTTP ' + response.status + ' ' + response.url);
          return response;
        }, error => {
          send('error', 'Fetch failed: ' + format(error));
          throw error;
        });
      };
      const sendXHR = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function (...args) {
        this.addEventListener('loadend', () => {
          if (this.status >= 400) send('error', 'XHR HTTP ' + this.status + ' ' + this.responseURL);
        }, { once: true });
        return Reflect.apply(sendXHR, this, args);
      };
    })();
    """#
}

final class BrowserPageWebView: WKWebView {
    private var isAgentDriven = false

    var hasWindowFocus: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }

        return responder.isDescendant(of: self)
    }

    func setAgentDriven(_ isDriven: Bool) {
        guard isAgentDriven != isDriven else { return }

        isAgentDriven = isDriven
        let selector = NSSelectorFromString("_setShouldSuppressFirstResponderChanges:")
        guard responds(to: selector), let method = method(for: selector) else { return }

        typealias Setter = @convention(c) (WKWebView, Selector, Bool) -> Void
        unsafeBitCast(method, to: Setter.self)(self, selector, isDriven)
    }

    override func mouseDown(with event: NSEvent) {
        if isAgentDriven, !hasWindowFocus { window?.makeFirstResponder(self) }
        super.mouseDown(with: event)
    }
}

@Observable
final class BrowserDownload: Identifiable {
    let id = UUID()
    var name = ""
    var destination: URL?
    var fraction = 0.0
    var isFinished = false
    var failed = false
}

private struct ClosedTab {
    let url: URL?
    let title: String
    let index: Int
    let isPinned: Bool
    let machine: Machine.ID?
}

@Observable
final class BrowserModel: NSObject, WKDownloadDelegate {
    static let searchKey = "browserSearchEngine"
    static let persistentDataKey = "browserKeepsWebsiteData"
    static let appearanceKey = "browserAppearance"
    static let developerToolsKey = "browserDeveloperTools"
    static let snapshotErrorHost = "berth-missing.invalid"
    private static let pinnedKey = "browserPinnedTabs"
    private static let sessionTabsKey = "browserSessionTabs"
    private static let closedTabLimit = 20
    private static let ephemeralStore = WKWebsiteDataStore.nonPersistent()
    private static let faviconSession = URLSession(configuration: .ephemeral)
    private static let historyFile = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "browser-history.json")
    private static let historyWriter = DispatchQueue(label: "dev.gustaf.berth.browser-history", qos: .utility)

    private struct Saved: Codable {
        let url: URL?
        let title: String
        let lockedURL: URL?
        let machine: Machine.ID?
    }

    var pinned: [BrowserTab] = []
    var sessionTabs: [String: [BrowserTab]] = [:]
    var selectedIDs: [String: BrowserTab.ID] = [:]
    var downloads: [BrowserDownload] = []
    var addressFocusRequests = 0
    var showsHistory = false
    private(set) var history = BrowserHistory()
    @ObservationIgnored private var canSaveHistory = false
    @ObservationIgnored private var closedTabs: [String: [ClosedTab]] = [:]
    let access = BrowserAccess(subject: .browser)
    let scrollerStyle = SystemScrollerStyle()
    @ObservationIgnored unowned let store: Store
    @ObservationIgnored private var appearanceObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var snapshotRules: WKContentRuleList?
    @ObservationIgnored lazy var extensions = BrowserExtensions(browser: self, websiteDataStore: websiteDataStore, rules: snapshotRules)
    @ObservationIgnored private(set) var allowsSnapshotErrorHost = false
    @ObservationIgnored private(set) var allowsSnapshotNetwork = false
    @ObservationIgnored var lastPaneSize = NSSize(width: 1280, height: 800)
    @ObservationIgnored private var downloadsByTask: [ObjectIdentifier: BrowserDownload] = [:]
    @ObservationIgnored private var progressObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]

    init(store: Store) {
        self.store = store
        super.init()
        scrollerStyle.onChange = { [weak self] in
            guard let self else { return }

            for tab in pinned + sessionTabs.values.flatMap(\.self) { tab.updateScrollerStyle() }
        }
        appearanceObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearance() }
        }
    }

    func applyAppearance() {
        let appearance = BrowserAppearance(rawValue: UserDefaults.standard.string(forKey: Self.appearanceKey) ?? "")?.appearance
        for tab in pinned + sessionTabs.values.flatMap(\.self) { tab.loadedWebView?.appearance = appearance }
    }

    var isSnapshot: Bool {
        Snapshot.output != nil
    }

    var sessionKey: String? {
        store.sessionTab.map(Self.key)
    }

    static func key(of tab: Tab) -> String {
        tab.sessionID ?? tab.id.uuidString
    }

    func tabs(in key: String) -> [BrowserTab] {
        sessionTabs[key] ?? []
    }

    func selectedTab(in key: String?) -> BrowserTab? {
        guard let key else { return nil }

        let all = pinned + tabs(in: key)
        return all.first { $0.id == selectedIDs[key] } ?? tabs(in: key).last ?? pinned.first
    }

    var shownTab: BrowserTab? {
        selectedTab(in: sessionKey)
    }

    var mayLoad: Bool {
        !isSnapshot || snapshotRules != nil
    }

    var persistsExtensions: Bool {
        guard store.persistsTabs, !isSnapshot else { return false }

        let defaults = UserDefaults.standard
        return defaults.object(forKey: "persistsTabs") == nil || defaults.bool(forKey: "persistsTabs")
    }

    var websiteDataStore: WKWebsiteDataStore {
        !isSnapshot && UserDefaults.standard.bool(forKey: Self.persistentDataKey) ? .default() : Self.ephemeralStore
    }

    var extensionPopupFallback: NSView? {
        store.shownPane == .browser ? store.sessionPaneView : nil
    }

    func focusExtensionWindow(_ key: String) -> Bool {
        if sessionKey != key {
            guard let session = store.tabs.first(where: { Self.key(of: $0) == key }), store.activate(.tab(session.id)) else { return false }
        }

        store.showBrowserPane()
        return true
    }

    func focusExtensionPane(_ key: String?) {
        if extensions.focusedKey != key { extensions.popup?.close() }
        extensions.updateWindows(focus: .some(key), in: self)
    }

    func isExtensionPage(_ url: URL) -> Bool {
        url.scheme == "webkit-extension" && extensions.controller.extensionContext(for: url) != nil
    }

    func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        configuration.applicationNameForUserAgent = "Version/\(major).0 Safari/605.1.15"
        configuration.websiteDataStore = websiteDataStore
        configuration.webExtensionController = extensions.controller
        // WebKit exposes in-app inspection through private API.
        let preferences = configuration.preferences
        if UserDefaults.standard.bool(forKey: Self.developerToolsKey), preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) {
            preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
        if let snapshotRules { configuration.userContentController.add(snapshotRules) }
        return configuration
    }

    func prepareSnapshotRules(allowsErrorHost: Bool = false, allowsAll: Bool = false) async {
        let errorHost = Self.snapshotErrorHost.replacing(".", with: #"\."#)
        let allowed = allowsAll ? [".*"] : ["^file:", "^data:", "^about:"] + (allowsErrorHost ? ["^https?://\(errorHost)(:[0-9]+)?/"] : [])
        let rules: [[String: [String: String]]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]] + allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
        guard let data = try? JSONSerialization.data(withJSONObject: rules) else { return }

        snapshotRules = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "berth-browser-snapshot", encodedContentRuleList: String(decoding: data, as: UTF8.self))
        allowsSnapshotErrorHost = allowsErrorHost
        allowsSnapshotNetwork = allowsAll
        print("snapshot browser rules \(snapshotRules == nil ? "failed, nothing loads" : "compiled")")
    }

    @discardableResult
    func open(_ url: URL?, in key: String, title: String = "", opener: BrowserTab? = nil, selects: Bool = true, fromAgent: Bool = false, pinned isPinned: Bool = false, at index: Int? = nil) -> BrowserTab {
        let machine = opener == nil ? store.tabs.first { Self.key(of: $0) == key }?.remote?.connection.id : opener?.elsewhere?.machine
        let tab = BrowserTab(url: url, title: title, machine: machine, browser: self, fromAgent: fromAgent)
        tab.focusesBlankAddress = !fromAgent
        if !selects, fromAgent, selectedIDs[key] == nil { selectedIDs[key] = selectedTab(in: key)?.id }
        if isPinned {
            pinned.insert(tab, at: min(index ?? pinned.count, pinned.count))
        } else {
            let localIndex = max(0, (index ?? Int.max) - pinned.count)
            sessionTabs[key, default: []].insert(tab, at: min(localIndex, tabs(in: key).count))
        }
        if selects { selectedIDs[key] = tab.id }
        if selects, url == nil, !fromAgent { addressFocusRequests += 1 }
        extensions.updateWindows(opening: key, in: self)
        save()
        return tab
    }

    func setAgentAccess(_ decision: BrowserAccess.Decision, for key: String) {
        access.decide(decision, for: key)
        guard decision == .denied else { return }

        for tab in tabs(in: key) { tab.isDrivenByAgent = false }
    }

    func openFromPage(_ url: URL, opener: BrowserTab, selects: Bool = true) {
        let key = sessionTabs.first { $0.value.contains { $0 === opener } }?.key ?? sessionKey
        guard let key else { return }

        let isAgentInteraction = opener.isHandlingAgentInteraction
        let canSelect = !isAgentInteraction || sessionKey != key || store.canShowAgentBrowser(in: key)
        open(opener.original(url), in: key, opener: opener, selects: selects && canSelect, fromAgent: isAgentInteraction)
    }

    func select(_ tab: BrowserTab, in key: String) {
        tab.focusesBlankAddress = true
        selectedIDs[key] = tab.id
        extensions.updateWindows(opening: key, in: self)
    }

    func selectTab(number: Int? = nil, offset: Int = 0) {
        guard let key = sessionKey, let current = shownTab else { return }

        let candidates = pinned + tabs(in: key)
        let index: Int
        if let number {
            index = number == 9 ? candidates.count - 1 : number - 1
        } else {
            guard let currentIndex = candidates.firstIndex(where: { $0 === current }) else { return }

            index = (currentIndex + offset + candidates.count) % candidates.count
        }
        guard candidates.indices.contains(index), candidates[index] !== current else { return }

        let target = candidates[index]
        target.needsPageFocus = target.url != nil
        select(target, in: key)
    }

    func close(_ tab: BrowserTab, in key: String) {
        let isPinned = pinned.contains { $0 === tab }
        let siblings = isPinned ? pinned : tabs(in: key)
        let index = siblings.firstIndex { $0 === tab } ?? 0
        if tab.url != nil {
            closedTabs[key, default: []].append(ClosedTab(url: tab.url, title: tab.title, index: index, isPinned: isPinned, machine: tab.elsewhere?.machine))
            if closedTabs[key, default: []].count > Self.closedTabLimit { closedTabs[key]?.removeFirst() }
        }
        pinned.removeAll { $0 === tab }
        sessionTabs[key]?.removeAll { $0 === tab }
        if selectedIDs[key] == tab.id {
            let remaining = siblings.filter { $0 !== tab }
            selectedIDs[key] = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        }
        extensions.updateWindows(in: self)
        tab.unload()
        save()
    }

    var canReopenClosedTab: Bool {
        sessionKey.map { closedTabs[$0]?.isEmpty == false } ?? false
    }

    func reopenClosedTab(in key: String) {
        guard let closed = closedTabs[key]?.popLast() else { return }

        let tab = BrowserTab(url: closed.url, title: closed.title, machine: closed.machine, browser: self)
        if closed.isPinned { pin(tab, at: closed.index) } else { unpin(tab, into: key, at: closed.index) }
        tab.needsPageFocus = true
        select(tab, in: key)
    }

    func pin(_ tab: BrowserTab, at index: Int? = nil) {
        for key in sessionTabs.keys { sessionTabs[key]?.removeAll { $0 === tab } }
        pinned.removeAll { $0 === tab }
        pinned.insert(tab, at: min(index ?? pinned.count, pinned.count))
        extensions.updateWindows(in: self)
        save()
    }

    func unpin(_ tab: BrowserTab, into key: String, at index: Int? = nil) {
        pinned.removeAll { $0 === tab }
        tab.lockedURL = nil
        sessionTabs[key]?.removeAll { $0 === tab }
        let count = tabs(in: key).count
        sessionTabs[key, default: []].insert(tab, at: min(index ?? count, count))
        extensions.updateWindows(opening: key, in: self)
        save()
    }

    func move(_ tab: BrowserTab, beside target: BrowserTab, edge: HorizontalEdge, in key: String) {
        guard tab !== target else { return }

        let isPinned = pinned.contains { $0 === target }
        let siblings = (isPinned ? pinned : tabs(in: key)).filter { $0 !== tab }
        guard let index = siblings.firstIndex(where: { $0 === target }) else { return }

        let destination = index + (edge == .trailing ? 1 : 0)
        if isPinned { pin(tab, at: destination) } else { unpin(tab, into: key, at: destination) }
    }

    func lock(_ tab: BrowserTab) {
        guard pinned.contains(where: { $0 === tab }), let url = tab.url else { return }

        tab.lockedURL = url
        save()
    }

    func unlock(_ tab: BrowserTab) {
        tab.lockedURL = nil
        save()
    }

    func tab(withID id: String) -> BrowserTab? {
        (pinned + sessionTabs.values.flatMap(\.self)).first { $0.id.uuidString == id }
    }

    func discard(_ key: String) {
        let discarded = sessionTabs.removeValue(forKey: key) ?? []
        selectedIDs[key] = nil
        extensions.updateWindows(closing: key, in: self)
        for tab in discarded { tab.unload() }
        save()
    }

    func rekey(from old: String, to new: String) {
        guard old != new, let moved = sessionTabs.removeValue(forKey: old) else { return }

        sessionTabs[new, default: []] += moved
        selectedIDs[new] = selectedIDs.removeValue(forKey: old) ?? selectedIDs[new]
        if extensions.windows[old] != nil {
            let focus: String?? = extensions.focusedKey == old ? .some(new) : nil
            extensions.updateWindows(opening: new, closing: old, focus: focus, in: self)
        }
        save()
    }

    func release(_ key: String) {
        extensions.updateWindows(closing: key, in: self)
        for tab in tabs(in: key) { tab.unload() }
    }

    func focusAddress() {
        guard let key = sessionKey else { return }

        if selectedTab(in: key) == nil {
            open(nil, in: key)
        } else {
            addressFocusRequests += 1
        }
    }

    func perform(_ action: AppAction) {
        if action == .openLocation { return focusAddress() }
        if action == .showBrowserHistory { return showsHistory.toggle() }
        guard let key = sessionKey else { return }

        if action == .newBrowserTab {
            open(nil, in: key)
            return
        }
        if action == .reopenBrowserTab { return reopenClosedTab(in: key) }
        guard let tab = shownTab else { return }

        if action == .findInPage { return tab.openFind() }
        if action == .findNextInPage || action == .findPreviousInPage {
            Task { await tab.stepFind(backwards: action == .findPreviousInPage) }
            return
        }

        if action == .closeBrowserTab {
            close(tab, in: key)
            if pinned.isEmpty, tabs(in: key).isEmpty { store.hideSessionPanel() }
            return
        }
        if action == .reloadPage, tab.loadedWebView != nil { tab.reload() }
        if action == .showWebInspector { tab.showInspector() }
        if action == .browserBack { tab.loadedWebView?.goBack() }
        if action == .browserForward { tab.loadedWebView?.goForward() }
    }

    func openOutside(_ url: URL) {
        guard !isSnapshot else {
            print("snapshot openURL \(url.absoluteString)")
            return
        }

        NSWorkspace.shared.open(url)
    }

    func save() {
        guard store.persistsTabs else { return }

        let encode = { (tabs: [BrowserTab]) in tabs.compactMap { tab in tab.url.map { Saved(url: $0, title: tab.title, lockedURL: nil, machine: tab.elsewhere?.machine) } } }
        let savedPinned = pinned.compactMap { tab in tab.url.map { Saved(url: $0, title: tab.title, lockedURL: tab.lockedURL, machine: tab.elsewhere?.machine) } }
        UserDefaults.standard.set(try? JSONEncoder().encode(savedPinned), forKey: Self.pinnedKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(sessionTabs.filter { !$0.value.isEmpty }.mapValues(encode)), forKey: Self.sessionTabsKey)
    }

    func restore() {
        let decoder = JSONDecoder()
        if let data = UserDefaults.standard.data(forKey: Self.pinnedKey), let saved = try? decoder.decode([Saved].self, from: data) {
            pinned = saved.map { BrowserTab(url: $0.url, title: $0.title, lockedURL: $0.lockedURL, machine: $0.machine, browser: self) }
        }
        if let data = UserDefaults.standard.data(forKey: Self.sessionTabsKey), let saved = try? decoder.decode([String: [Saved]].self, from: data) {
            sessionTabs = saved.mapValues { tabs in tabs.map { BrowserTab(url: $0.url, title: $0.title, machine: $0.machine, browser: self) } }
        }
        guard persistsHistory else { return }

        // swiftlint:disable:next blocking_io - history is read once at launch restore, before any visit is recorded; an async load would race recordVisit
        let savedHistory = (try? Data(contentsOf: Self.historyFile)).flatMap { try? decoder.decode(BrowserHistory.self, from: $0) }
        history = savedHistory ?? BrowserHistory()
        canSaveHistory = savedHistory != nil
    }

    func recordVisit(url: URL, title: String) {
        guard WebAddress.allows(url) else { return }

        history.record(url: url, title: title, at: .now)
        canSaveHistory = true
        saveHistory()
    }

    func updateHistoryTitle(_ title: String, for url: URL) {
        let previous = history
        history.setTitle(title, for: url)
        if history != previous { saveHistory() }
    }

    func clearHistory() {
        guard !history.entries.isEmpty else { return }

        history.clear()
        saveHistory()
    }

    func removeHistory(ids: Set<String>) {
        let count = history.entries.count
        history.remove(ids: ids)
        if history.entries.count != count { saveHistory() }
    }

    func seedHistory(_ history: BrowserHistory) {
        self.history = history
    }

    private var persistsHistory: Bool {
        guard store.persistsTabs, !isSnapshot else { return false }

        let defaults = UserDefaults.standard
        return defaults.object(forKey: "persistsTabs") == nil || defaults.bool(forKey: "persistsTabs")
    }

    private func saveHistory() {
        guard canSaveHistory, persistsHistory else { return }

        let file = Self.historyFile
        Self.historyWriter.async { [history] in
            guard let data = try? JSONEncoder().encode(history) else { return }

            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    func favicon(of webView: WKWebView, elsewhere: LoopbackRewrite?) async -> NSImage? {
        let script = "(() => { const links = [...document.querySelectorAll('link[rel~=\"icon\"]')]; const link = links.find((l) => l.sizes && /32|16/.test(l.sizes.value)) || links[0]; return link ? link.href : (location.protocol.startsWith('http') ? location.origin + '/favicon.ico' : null); })()"
        guard let href = try? await webView.evaluateJavaScript(script) as? String, let link = URL(string: href) else { return nil }

        // Only the page itself can load an icon through the tunnel.
        let isTunnelled = elsewhere.map { $0.host == link.host(percentEncoded: false) } == true
        guard let url = isTunnelled ? await dataURL(of: link, in: webView) : link, let scheme = url.scheme?.lowercased() else { return nil }

        if scheme == "data" || scheme == "file" { return await Task.detached { try? Data(contentsOf: url) }.value.flatMap(NSImage.init(data:)) }
        guard !isSnapshot, scheme == "http" || scheme == "https" else { return nil }

        return await (try? Self.faviconSession.data(from: url).0).flatMap(NSImage.init(data:))
    }

    func track(_ download: WKDownload) {
        download.delegate = self
        let entry = BrowserDownload()
        downloadsByTask[ObjectIdentifier(download)] = entry
        progressObservations[ObjectIdentifier(download)] = download.progress.observe(\.fractionCompleted) { [weak entry] progress, _ in
            let fraction = progress.fractionCompleted
            Task { @MainActor in entry?.fraction = fraction }
        }
        downloads.append(entry)
    }

    func download(_ download: WKDownload, decideDestinationUsing _: URLResponse, suggestedFilename: String) async -> URL? {
        guard !isSnapshot, let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return nil }

        let name = (suggestedFilename as NSString).deletingPathExtension
        let suffix = (suggestedFilename as NSString).pathExtension
        let candidates = [suggestedFilename] + (2...999).map { suffix.isEmpty ? "\(name) \($0)" : "\(name) \($0).\(suffix)" }
        let destination = await Task.detached {
            candidates.lazy.map { folder.appending(path: $0) }.first { url in !assertingOffMain { FileManager.default.fileExists(atPath: url.path) } }
        }.value
        downloadsByTask[ObjectIdentifier(download)]?.name = destination?.lastPathComponent ?? suggestedFilename
        downloadsByTask[ObjectIdentifier(download)]?.destination = destination
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        downloadsByTask[ObjectIdentifier(download)]?.isFinished = true
        finish(download)
    }

    func download(_ download: WKDownload, didFailWithError _: any Error, resumeData _: Data?) {
        downloadsByTask[ObjectIdentifier(download)]?.failed = true
        finish(download)
    }

    private func finish(_ download: WKDownload) {
        downloadsByTask[ObjectIdentifier(download)] = nil
        progressObservations[ObjectIdentifier(download)] = nil
    }
}
