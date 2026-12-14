#if DEBUG
import AppKit
import BerthCore
import SwiftUI
import WebKit

extension Snapshot {
    static func captureBrowserExtension(store: Store, window _: NSWindow, output: URL) async {
        let defaults = UserDefaults.standard
        guard let session = browserFixtures?.first, let paths = defaults.string(forKey: "snapshotBrowserExtension"), let pageText = defaults.string(forKey: "snapshotBrowserExtensionPage") else { return }

        let page = pageText.hasPrefix("http") ? URL(string: pageText) : URL(filePath: pageText)
        guard let page else { fail("invalid -snapshotBrowserExtensionPage") }

        await store.browser.prepareSnapshotRules(allowsAll: true)
        let extensions = store.browser.extensions
        extensions.grantsForSnapshot = true
        extensions.nativeHostDirectories = defaults.string(forKey: "snapshotNativeHosts").map { [URL(filePath: $0)] } ?? []
        extensions.setEnabled(true)
        for path in paths.split(separator: ",") {
            do { try await extensions.add(contentsOf: URL(filePath: String(path))) } catch { fail("could not add \(path): \(error.localizedDescription)") }
        }
        await extensions.waitForLoads()
        for entry in extensions.entries {
            print("extension \(entry.name) chromeID \(entry.chromeID ?? "none") loaded \(extensions.contexts[entry.id] != nil) error \(extensions.errors[entry.id] ?? "none")")
        }

        try? await Task.sleep(for: .seconds(defaults.double(forKey: "snapshotBrowserExtensionDelay")))
        let parent = UUID()
        store.openShell(cwd: session.cwd, id: parent)
        store.tabs.replaceAll(store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: session.cwd, sessionID: session.id, terminal: $0.terminal) : $0 })
        store.activate(.tab(parent))
        for index in (defaults.string(forKey: "snapshotBrowserExtensionPinned") ?? "").split(separator: ",").compactMap({ Int($0) }) where extensions.entries.indices.contains(index) {
            extensions.setPinned(true, for: extensions.entries[index].id)
        }
        let tab = store.browser.open(page, in: session.id, title: "Extension fixture")
        store.showBrowserPane()
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if tab.webView.responds(to: selector) { tab.webView.perform(selector, with: nil) }
        try? await Task.sleep(for: .seconds(4 + defaults.double(forKey: "snapshotBrowserExtensionDelay")))

        if defaults.bool(forKey: "snapshotBrowserExtensionSwitch") {
            let other = UUID()
            store.openShell(cwd: session.cwd, id: other)
            store.tabs.replaceAll(store.tabs.map { $0.id == other ? Tab(id: other, kind: .claude, cwd: session.cwd, sessionID: "\(session.id)-other", terminal: $0.terminal) : $0 })
            store.activate(.tab(parent))
            store.activate(.tab(other))
            print("extension switched to \(session.id)-other")
            try? await Task.sleep(for: .seconds(3))
        }

        let background = try? await tab.webView.evaluateJavaScript("document.body ? getComputedStyle(document.body).backgroundColor : 'none'") as? String
        print("extension page background \(background ?? "unavailable")")
        for entry in tab.console(since: 0).console ?? [] { print("extension page console \(entry.level) \(entry.text)") }
        let actions = extensions.actions(for: tab)
        for item in actions {
            print("extension action \(item.entry.name) badge \"\(item.action.badgeText)\" label \"\(item.action.label)\" enabled \(item.action.isEnabled) popup \(item.action.presentsPopup) icon \(item.action.icon(for: CGSize(width: 18, height: 18)) != nil)")
        }

        if defaults.bool(forKey: "snapshotBrowserExtensionMenu") {
            let menu = BrowserExtensionMenu(browser: store.browser, tab: tab) { _ in }.background(.background)
            let renderer = ImageRenderer(content: menu)
            renderer.scale = 2
            let menuURL = output.deletingPathExtension().appendingPathExtension("menu.png")
            guard let tiff = renderer.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]), (try? png.write(to: menuURL)) != nil else { fail("could not write \(menuURL.path)") }

            print("extension menu image \(menuURL.path)")
        }

        print("extension native connections alive \(extensions.ports.count)")
        for entry in extensions.entries { print("extension final error \(entry.name) \(extensions.errors[entry.id] ?? "none")") }

        guard defaults.bool(forKey: "snapshotBrowserExtensionPopup"), let first = actions.first else { return }

        let webView = first.action.popupWebView
        guard let webView else { fail("extension has no popup") }

        let host = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 360, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        webView.frame = NSRect(x: 0, y: 0, width: 360, height: 260)
        host.contentView = webView
        try? await Task.sleep(for: .seconds(2))
        let text = try? await webView.evaluateJavaScript("document.title + ' | ' + document.body.innerText") as? String
        print("extension popup \(text?.replacing("\n", with: " / ") ?? "unavailable")")
        let image = try? await webView.takeSnapshot(configuration: nil)
        let popupURL = output.deletingPathExtension().appendingPathExtension("popup.png")
        guard let tiff = image?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]), (try? png.write(to: popupURL)) != nil else { fail("could not write \(popupURL.path)") }

        print("extension popup image \(popupURL.path)")
    }
}
#endif
