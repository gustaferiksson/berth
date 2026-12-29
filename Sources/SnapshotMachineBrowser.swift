#if DEBUG
import AppKit
import BerthCore
import Foundation
import Network
import WebKit

/// A dev server on the Mac that shares its sessions. Its pages name localhost themselves, as real ones do.
enum SnapshotDevServer {
    static let port = RemoteServer.port + 1000
    static let page = URL(string: "http://localhost:\(port)/")!
    static let unusedPort = RemoteServer.port + 1002
    private static let socketPort = RemoteServer.port + 1001
    private static let icon = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:]) ?? Data()
    private static var listeners: [NWListener] = []

    // Vite listens on ::1 only, others on 127.0.0.1 only.
    static func start() throws {
        let http = NWParameters.tcp
        http.requiredLocalEndpoint = .hostPort(host: "::1", port: NWEndpoint.Port(rawValue: port)!)
        let socket = NWParameters.tcp
        socket.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        socket.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: socketPort)!)
        listeners = try [NWListener(using: http), NWListener(using: socket)]
        listeners[0].newConnectionHandler = { connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                connection.send(content: MainActor.assumeIsolated { response(to: request) }, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listeners[1].newConnectionHandler = { connection in
            connection.start(queue: .main)
            connection.send(content: Data("reloaded".utf8), contentContext: NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), isComplete: true, completion: .idempotent)
        }
        for listener in listeners { listener.start(queue: .main) }
    }

    private static func response(to request: String) -> Data {
        let host = request.firstMatch(of: /(?i)\r\nHost: ([^\r]+)/)?.1 ?? "none"
        let page = """
        <!doctype html><link rel="icon" href="/icon.png"><h1>Dev server</h1><p>This page comes from the other Mac.</p>
        <a href="http://localhost:\(port)/next">Next</a>
        <script src="http://localhost:\(port)/host.js"></script>
        <script>new WebSocket('ws://localhost:\(socketPort)').onmessage = event => { window.socketText = event.data; };</script>
        """
        let (status, type, body): (String, String, Data) = switch request.split(separator: " ").dropFirst().first ?? "" {
        case "/": ("200 OK", "text/html", Data(page.utf8))
        case "/next": ("200 OK", "text/html", Data("<!doctype html><title>Next page</title><h1>Next</h1>".utf8))
        case "/host.js": ("200 OK", "text/javascript", Data("window.scriptHost = '\(host)';".utf8))
        case "/icon.png": ("200 OK", "image/png", icon)
        case "/large": ("200 OK", "application/octet-stream", Data(count: 3 << 20))
        case "/redirect": ("302 Found\r\nLocation: http://localhost:\(port)/next", "text/plain", Data())
        default: ("404 Not Found", "text/plain", Data())
        }
        return Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
    }
}

extension Snapshot {
    static func checkMachineBrowser(store: Store, session: String, connection: MachineConnection, check: (String, () async -> Bool) async -> Void) async {
        let browser = store.browser
        let page = SnapshotDevServer.page
        let host = LoopbackRewrite(machine: connection.id).host
        func read(_ script: String, in tab: BrowserTab) async -> String { await (try? tab.loadedWebView?.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)).flatMap { $0.map { "\($0)" } } ?? "nothing" }

        await browser.prepareSnapshotRules(allowsAll: true)
        store.activate(.session(session))
        let tab = browser.open(page, in: session)
        store.showBrowserPane()
        _ = tab.webView
        await check("loads that Mac's localhost page") { await read("return document.querySelector('h1').textContent + ' ' + location.hostname + ' ' + isSecureContext", in: tab) == "Dev server \(host) true" && tab.loadError == nil }
        await check("shows it as localhost") { tab.url == page && tab.displayTitle == "localhost" && browser.history.entries.map(\.url) == [page] && tab.isTunnelled }
        await check("sends the page's own localhost requests there") { await read("return window.scriptHost", in: tab) == "\(host):\(SnapshotDevServer.port)" }
        await check("connects the page's WebSocket") { await read("return window.socketText", in: tab) == "reloaded" }
        await check("shows the page's icon") { tab.favicon != nil }
        await check("carries more than one window of data") { await read("return (await (await fetch('/large')).arrayBuffer()).byteLength", in: tab) == "\(3 << 20)" }

        _ = await read("document.querySelector('a').click()", in: tab)
        await check("follows a link to localhost") { tab.url == page.appending(path: "next") && tab.title == "Next page" }
        tab.load(page.appending(path: "redirect"))
        await check("follows a redirect to localhost") { await read("return location.hostname + location.pathname", in: tab) == host + "/next" && tab.url == page.appending(path: "next") }
        if let address = tab.loadedWebView?.url { browser.openFromPage(address, opener: tab) }
        await check("opens a page's new tab there") { browser.tabs(in: session).last !== tab && browser.tabs(in: session).last?.url == page.appending(path: "next") && browser.tabs(in: session).last?.isTunnelled == true }
        if let opened = browser.tabs(in: session).last { browser.close(opened, in: session) }

        let local = browser.open(page, in: "local")
        _ = local.webView
        await check("leaves a tab of this Mac alone") { await read("return window.scriptHost", in: local) == "localhost:\(SnapshotDevServer.port)" && !local.isTunnelled }
        browser.close(local, in: "local")

        tab.load(URL(string: "http://localhost:\(SnapshotDevServer.unusedPort)/")!)
        await check("explains a server that isn't running") { tab.loadError?.explanation == "The server on \(connection.machine.name) isn't accepting connections." && tab.url?.port == Int(SnapshotDevServer.unusedPort) }
        tab.load(page)
        await check("loads after an error") { await read("return window.socketText", in: tab) == "reloaded" && tab.loadError == nil }

        connection.disconnect()
        await check("frees its connections") { connection.tunnel.streams.isEmpty }
        await check("never falls back to this Mac") { await read("return await fetch('/next').then(() => 'loaded', () => 'refused')", in: tab) == "refused" }
        connection.connect()
        tab.load(page)
        let explanation = tab.loadError?.explanation
        await check("explains a Mac that isn't connected") { explanation == "\(connection.machine.name) isn't connected." }
        await check("loads the page again once connected") { await read("return window.scriptHost", in: tab) == "\(host):\(SnapshotDevServer.port)" && tab.loadError == nil }

        browser.pin(tab)
        browser.leave(connection.id)
        await check("stops a pinned tab when its Mac is removed") { tab.loadedWebView == nil && tab.loadError != nil && tab.url == page }
        tab.reload()
        _ = tab.webView
        await check("loads a pinned tab again") { await read("return document.querySelector('h1').textContent", in: tab) == "Dev server" && tab.loadError == nil }
        browser.unpin(tab, into: session)
    }

    /// The agent asks once the client has flagged its session, and opens a page when the user there allows it.
    static func openAgentPage(store: Store) async {
        while store.flaggedIDs.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
        guard let session = store.flaggedIDs.first.flatMap({ store.sessionsByID[$0] }) else { return print("no flagged session") }

        let refusal = await store.browser.access.authorize(key: session.id, title: session.title, session: session, folder: session.cwd, url: SnapshotDevServer.page.absoluteString)
        print("machine agent \(refusal ?? "may use the browser")")
        guard refusal == nil else { return }

        store.browser.open(SnapshotDevServer.page, in: session.id, title: "Agent page", selects: false, fromAgent: true)
    }

    static func checkMachineAgent(store: Store, session: String, connection: MachineConnection, check: (String, () async -> Bool) async -> Void) async {
        let browser = store.browser
        await check("shows what the agent there asks for") { browser.access.requests.map(\.key) == [session] && browser.access.requests.first.map { MachinePath.isElsewhere($0.folder) } == true }
        connection.disconnect()
        await check("drops the question while disconnected") { browser.access.requests.isEmpty }
        connection.connect()
        await check("shows the question again") { browser.access.requests.map(\.key) == [session] }
        await check("lists no page before the answer") { connection.pages.isEmpty }
        if let request = browser.access.requests.first { browser.access.resolve(request, with: .allowed) }
        await check("lists the page the agent opened there") { browser.remotePages.map(\.isDrivenByAgent) == [true] && browser.access.requests.isEmpty && browser.access.decisions.isEmpty }

        browser.open(nil, in: session)
        if let page = browser.remotePages.first { browser.open(page) }
        await check("opens the agent's page here") {
            guard let tab = browser.shownTab, tab.url == SnapshotDevServer.page, !tab.isDrivenByAgent else { return false }

            _ = tab.webView
            return await (try? tab.loadedWebView?.evaluateJavaScript("document.querySelector('h1').textContent")) as? String == "Dev server"
        }
    }
}
#endif
