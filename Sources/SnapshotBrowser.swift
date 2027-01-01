#if DEBUG
import AppKit
import BerthCore
import BerthUI
import os
import SwiftUI
import WebKit

extension Snapshot {
    static let browserFixtures: [SessionSummary]? = {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "snapshotBrowser") || defaults.bool(forKey: "snapshotBrowserError") else { return nil }

        let folder = NSTemporaryDirectory() + "berth-browser"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return [SessionSummary(id: "fixture-browser", cwd: folder, title: "Export invoices as CSV", lastActivity: .now)]
    }()

    private static let browserHistoryFixture: BrowserHistory = {
        let visits: [(address: String, title: String, daysAgo: Int, count: Int)] = [
            ("export.acme.test", "Acme Export", 0, 9),
            ("code.acme.test/billing/invoices", "acme/billing invoices", 0, 6),
            ("docs.acme.test/billing", "Billing documentation", 0, 4),
            ("status.acme.test", "Acme Status", 0, 2),
            ("acme.test/blog/export-csv", "Export invoices as CSV", 1, 5),
            ("docs.acme.test/api/invoices", "Invoice API reference", 1, 7),
            ("code.acme.test/billing/pull/418", "Add an invoice export endpoint", 1, 3),
            ("acme.test/changelog", "Acme changelog", 1, 1),
            ("docs.acme.test/api/pagination", "API pagination", 3, 4),
            ("status.acme.test/incidents", "Incident history", 3, 2),
            ("code.acme.test/billing/issues/29", "Preserve currency in CSV exports", 5, 3),
            ("acme.test/blog/webhooks", "Getting started with webhooks", 5, 1),
            ("docs.acme.test/quickstart", "Acme quickstart", 8, 5),
            ("acme.test", "Acme", 12, 2),
        ]
        let now = Date.now
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var history = BrowserHistory()
        for (index, visit) in visits.enumerated() {
            let url = URL(string: "https://\(visit.address)")!
            let day = calendar.date(byAdding: .day, value: -visit.daysAgo, to: today)!
            let lastVisit = min(now, day.addingTimeInterval(Double(visits.count - index) * 3600))
            for daysBeforeLastVisit in (0..<visit.count).reversed() {
                let date = calendar.date(byAdding: .day, value: -daysBeforeLastVisit, to: lastVisit)!
                history.record(url: url, title: visit.title, at: date)
            }
        }
        return history
    }()

    private static let browserPages: [(file: String, title: String, color: String, body: String)] = [
        ("docs.html", "Berth Docs", "#5b8def", "<h1>Berth Docs</h1><p>Sessions, Review and the Browser pane.</p>"),
        ("status.html", "Status Board", "#3fb950", "<h1>Status Board</h1><p>All systems normal.</p>"),
        ("invoices.html", "Invoices", "#d29922", """
        <h1>Invoices</h1><p>6 invoices this month for acme/billing</p>
        <table><tr><th>Invoice</th><th>Customer</th><th>Total</th><th>Status</th></tr>
        <tr><td>INV-1048</td><td>Northwind</td><td>€1 240,00</td><td>Paid</td></tr>
        <tr><td>INV-1047</td><td>Globex</td><td>€89,90</td><td>Open</td></tr>
        <tr><td>INV-1046</td><td>Initech</td><td>€4 312,50</td><td>Paid</td></tr>
        <tr><td>INV-1045</td><td>Umbrella</td><td>€310,00</td><td>Overdue</td></tr>
        <tr><td>INV-1044</td><td>Hooli</td><td>€2 015,75</td><td>Open</td></tr></table>
        """),
        ("api.html", "Export API", "#a371f7", "<h1>Export API</h1><p>Stream invoices as CSV from the billing service.</p><pre>GET /v1/invoices/export?format=csv</pre>"),
        ("pr.html", "Pull Request 418", "#f85149", "<h1>Export invoices as CSV</h1><p>feat/invoice-export into main</p>"),
        ("release.html", "Release Checklist", "#39c5cf", "<h1>Release Checklist</h1><ul><li>Verify the CSV headers</li><li>Publish the export documentation</li></ul>"),
    ]

    static func captureBrowserApproval(store: Store, window: NSWindow, output: URL) async {
        let access = store.browser.access
        var session = SessionSummary(id: "fixture-approval", cwd: "/Users/dev/acme-billing.worktrees/export-invoices-csv", title: "Export the invoice list as CSV with the new billing service headers and a download button", lastActivity: .now, branch: "feat/invoice-export")
        session.checkout = "/Users/dev/acme-billing"
        if UserDefaults.standard.bool(forKey: "snapshotBrowserApprovalPaneOpen") {
            let tab = UUID()
            store.openShell(cwd: session.cwd, id: tab)
            store.tabs.replaceAll(store.tabs.map { $0.id == tab ? Tab(id: tab, kind: .claude, cwd: session.cwd, sessionID: "fixture-open", terminal: $0.terminal) : $0 })
            store.activate(.tab(tab))
            store.showBrowserPane()
            try? await Task.sleep(for: .seconds(1))
        }
        let responder = window.firstResponder
        let pending = Task { await access.authorize(key: session.id, title: session.title, session: session, folder: session.cwd, url: "https://staging.acme.example/billing/invoices?status=open") }
        try? await Task.sleep(for: .seconds(2))
        guard window.attachedSheet == nil, let image = image(of: window),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              let request = access.requests.first
        else {
            fail("could not capture the nonmodal approval prompt")
        }
        guard window.firstResponder === responder else { fail("the approval prompt moved the first responder") }

        print("approval prompt probe PASS: first responder unchanged, pane \(store.shownPane?.rawValue ?? "hidden")")

        try? png.write(to: output)
        access.resolve(request, with: .denied)
        _ = await pending.value
        print("approval prompt saved to \(output.path)")
        exit(0)
    }

    static func captureBrowser(store: Store, output: URL) async {
        guard let session = browserFixtures?.first else { return }

        let defaults = UserDefaults.standard
        let showsError = defaults.bool(forKey: "snapshotBrowserError")
        let showsHistoryList = defaults.bool(forKey: "snapshotBrowser") && defaults.bool(forKey: "snapshotBrowserHistoryList")
        if showsHistoryList { store.browser.seedHistory(browserHistoryFixture) }
        let folder = URL(filePath: session.cwd)
        for page in browserPages {
            let icon = "data:image/svg+xml;base64," + Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><rect width='16' height='16' rx='4' fill='\(page.color)'/></svg>".utf8).base64EncodedString()
            let html = "<!doctype html><html><head><meta charset='utf-8'><title>\(page.title)</title><link rel='icon' href='\(icon)'><style>body{font:14px -apple-system,sans-serif;margin:32px;color:#1f2328}@media(prefers-color-scheme:dark){body{background:#1e1f22;color:#e6e6e6}}table{border-collapse:collapse;width:100%}td,th{text-align:left;padding:8px;border-bottom:1px solid #8884}</style></head><body>\(page.body)</body></html>"
            try? Data(html.utf8).write(to: folder.appending(path: page.file))
        }
        await store.browser.prepareSnapshotRules(allowsErrorHost: showsError)

        let parent = UUID()
        store.openShell(cwd: session.cwd, id: parent)
        store.tabs.replaceAll(store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: session.cwd, sessionID: session.id, terminal: $0.terminal) : $0 })
        store.activate(.tab(parent))
        for (index, page) in browserPages.enumerated() {
            let tab = store.browser.open(folder.appending(path: page.file), in: session.id, title: page.title)
            if index < 2 { store.browser.pin(tab) }
        }
        store.browser.select(store.browser.tabs(in: session.id)[0], in: session.id)
        if showsError {
            store.browser.open(URL(string: "http://\(BrowserModel.snapshotErrorHost)")!, in: session.id)
        }
        store.showBrowserPane()
        for tab in store.browser.pinned + store.browser.tabs(in: session.id) where tab.url != nil {
            let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
            if tab.webView.responds(to: selector) { tab.webView.perform(selector, with: nil) }
        }
        try? await Task.sleep(for: .seconds(3))
        if showsError, let tab = store.browser.shownTab { await tab.waitForNavigation(in: tab.webView) }

        let shown = store.browser.shownTab
        if showsError { print("browser error \(shown?.loadError?.title ?? "unavailable")") }
        print("browser pane \(store.shownPane?.rawValue ?? "hidden"), pinned \(store.browser.pinned.map(\.displayTitle)), session \(store.browser.tabs(in: session.id).map(\.displayTitle)), shown \(shown?.displayTitle ?? "none")")
        if showsHistoryList {
            let host = NSHostingView(rootView: BrowserHistoryView(browser: store.browser).background(Color(nsColor: .windowBackgroundColor)).environment(\.ghosttyTheme, store.theme).preferredColorScheme(store.theme.isDark ? .dark : .light))
            host.sizingOptions = []
            let sheetWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
            sheetWindow.isReleasedWhenClosed = false
            sheetWindow.appearance = NSAppearance(named: store.theme.isDark ? .darkAqua : .aqua)
            sheetWindow.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .seconds(1))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("could not capture the browser history list") }

            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]),
                  (try? png.write(to: output)) != nil
            else { fail("could not write \(output.path)") }

            ProcessAncestry.hangUpDescendants()
            exit(0)
        }
    }
}
#endif
