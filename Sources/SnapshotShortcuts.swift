#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal

extension Snapshot {
    static let probesShortcutsBrowser = UserDefaults.standard.bool(forKey: "snapshotShortcutsBrowser")
    private static let browserFocusPage = URL(string: "data:text/html;base64," + Data("""
    <!doctype html><title>Focus Fixture</title>
    <input id="first" autofocus><input id="second">
    """.utf8).base64EncodedString())!
    static let probesShortcutsFiles = UserDefaults.standard.bool(forKey: "snapshotShortcutsFiles")

    private static func press(_ characters: String, keyCode: UInt16, flags: NSEvent.ModifierFlags = .command, in window: NSWindow, store: Store) async {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { fail("could not build key event \(characters)") }

        let stamp = store.lastKeyInput
        NSApp.postEvent(event, atStart: false)
        try? await Task.sleep(for: .milliseconds(100))
        print("shortcut key \(characters) flags \(flags.rawValue) reached monitor \(store.lastKeyInput != stamp)")
        try? await Task.sleep(for: .milliseconds(250))
    }

    private static func makeKeyForProbe(_ window: NSWindow) {
        window.identifier = NSUserInterfaceItemIdentifier("main-snapshot")
        let keyWindow: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        let isKey: @convention(block) (NSWindow) -> Bool = { $0 === window }
        method_setImplementation(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow))!, imp_implementationWithBlock(keyWindow))
        method_setImplementation(class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow))!, imp_implementationWithBlock(isKey))
        window.becomeKey()
    }

    private static func report(_ name: String, _ passed: Bool, _ detail: String) {
        print("shortcut \(name) \(passed ? "PASS" : "FAIL") \(detail)")
        if !passed { shortcutFailures += 1 }
    }

    private nonisolated(unsafe) static var shortcutFailures = 0

    private static func printMenus(_ context: String) async {
        for name in ["File", "Window"] {
            guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == name })?.submenu else { continue }

            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            try? await Task.sleep(for: .milliseconds(300))
            let rows = menu.items.filter { !$0.isSeparatorItem && ($0.keyEquivalent.contains { "tw1[]9".contains($0) } || $0.title.hasPrefix("Close")) }.map { "\($0.title) [\(($0.keyEquivalentModifierMask.contains(.shift) ? "shift+" : "") + $0.keyEquivalent)]" }
            print("shortcut \(context) \(name) menu \(rows)")
        }
    }

    static func captureShortcutsBrowser(store: Store, window: NSWindow) async {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !home.isEmpty else { fail("-snapshotShortcutsBrowser needs CFFIXED_USER_HOME") }

        await store.browser.prepareSnapshotRules()
        guard store.browser.mayLoad else { fail("could not prepare local browser fixture rules") }

        makeKeyForProbe(window)

        let session = UUID()
        store.openShell(cwd: home, command: "exec cat", id: session)
        store.tabs.replaceAll(store.tabs.map { Tab(id: $0.id, kind: .claude, cwd: home, sessionID: $0.id.uuidString, terminal: $0.terminal) })
        store.activate(.tab(session))
        try? await Task.sleep(for: .milliseconds(800))
        guard let claude = store.tabs.first(where: { $0.id == session }), let terminal = claude.terminal.attachedPlatformView, terminal.window === window else { fail("fixture terminal did not mount") }

        let key = BrowserModel.key(of: claude)
        _ = store.browser.open(browserFocusPage, in: key)
        _ = store.browser.open(browserFocusPage, in: key)
        store.browser.selectTab(number: 1)
        guard window.makeFirstResponder(terminal) else { fail("could not focus the terminal") }

        let reset = {
            for tab in store.tabs where tab.kind == .shell { store.close(tab.id) }
            store.activate(.tab(session))
            if store.shownPane != .browser { store.showBrowserPane() }
            window.makeFirstResponder(terminal)
        }
        let shells = { store.tabs.count(where: { $0.kind == .shell }) }
        let browserTabs = { store.browser.tabs(in: key).count }
        let selectedIndex = { store.browser.tabs(in: key).firstIndex { $0 === store.browser.shownTab } ?? -1 }
        let inField = { (window.firstResponder as? NSTextView)?.isFieldEditor == true }

        await press("b", keyCode: 11, flags: [.command, .shift], in: window, store: store)
        let landed = window.firstResponder.map { "\(type(of: $0))" } ?? "nil"
        window.makeFirstResponder(terminal)
        report("cmd-shift-b shows Browser, focus returned to the terminal", store.shownPane == .browser && window.firstResponder === terminal, "pane \(store.shownPane?.rawValue ?? "-"), focus had landed in \(landed)")
        await printMenus("Browser")

        var shellCount = shells()
        var tabCount = browserTabs()
        await press("t", keyCode: 17, in: window, store: store)
        report("cmd-t in Browser", shells() == shellCount && browserTabs() == tabCount + 1, "terminals \(shellCount) to \(shells()), browser tabs \(tabCount) to \(browserTabs())")

        reset()
        let requests = store.browser.addressFocusRequests
        await press("l", keyCode: 37, in: window, store: store)
        report("cmd-l in Browser", store.browser.addressFocusRequests > requests || inField(), "address focus requests \(requests) to \(store.browser.addressFocusRequests), field editor \(inField())")

        reset()
        store.browser.selectTab(number: 2)
        let selectedBefore = selectedIndex()
        await press("1", keyCode: 18, in: window, store: store)
        report("cmd-1 in Browser", selectedBefore == 1 && selectedIndex() == 0 && store.selectedTabID == session, "selected tab \(selectedBefore) to \(selectedIndex())")

        reset()
        let sessions = store.tabs.count
        (shellCount, tabCount) = (shells(), browserTabs())
        await press("w", keyCode: 13, in: window, store: store)
        report("cmd-w in Browser", shells() == shellCount && browserTabs() == tabCount - 1 && store.tabs.count == sessions, "terminals \(shellCount) to \(shells()), browser tabs \(tabCount) to \(browserTabs()), tabs \(sessions) to \(store.tabs.count)")

        reset()
        tabCount = browserTabs()
        await press("t", keyCode: 17, flags: [.command, .shift], in: window, store: store)
        report("cmd-shift-t in Browser", browserTabs() == tabCount + 1, "browser tabs \(tabCount) to \(browserTabs())")

        reset()
        let before = selectedIndex()
        await press("]", keyCode: 30, flags: [.command, .shift], in: window, store: store)
        report("cmd-shift-] in Browser", selectedIndex() >= 0 && selectedIndex() != before && store.selectedTabID == session, "selected tab \(before) to \(selectedIndex())")

        reset()
        let findPage = URL(string: "data:text/html;base64," + Data("<!doctype html><title>Find Fixture</title><p>berth anchor berth tide berth</p>".utf8).base64EncodedString())!
        let findTab = store.browser.open(findPage, in: key)
        try? await Task.sleep(for: .seconds(2))
        if let webView = findTab.loadedWebView { window.makeFirstResponder(webView) }
        await press("f", keyCode: 3, in: window, store: store)
        report("cmd-f in Browser opens the find bar", findTab.find != nil, "find bar \(findTab.find != nil ? "open" : "absent")")
        await findTab.setFindQuery("berth")
        report("typing a word counts matches", findTab.find?.total == 3 && findTab.find?.selected == 0, "total \(findTab.find?.total.map(String.init) ?? "-"), selected \(findTab.find?.selected.map(String.init) ?? "-")")
        if let output = UserDefaults.standard.string(forKey: "snapshotShortcutsImage"), let image = image(of: window) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
        }
        await press("g", keyCode: 5, in: window, store: store)
        report("cmd-g advances", findTab.find?.selected == 1, "selected \(findTab.find?.selected.map(String.init) ?? "-")")
        await press("g", keyCode: 5, flags: [.command, .shift], in: window, store: store)
        report("shift-cmd-g goes back", findTab.find?.selected == 0, "selected \(findTab.find?.selected.map(String.init) ?? "-")")
        await press("\u{1B}", keyCode: 53, flags: [], in: window, store: store)
        report("esc closes the find bar", findTab.find == nil, "find bar \(findTab.find != nil ? "open" : "closed")")

        reset()
        await press("b", keyCode: 11, flags: [.command, .shift], in: window, store: store)
        window.makeFirstResponder(terminal)
        report("cmd-shift-b hides Browser", store.shownPane != .browser, "pane \(store.shownPane?.rawValue ?? "-")")
        (shellCount, tabCount) = (shells(), browserTabs())
        await press("t", keyCode: 17, in: window, store: store)
        report("cmd-t in Terminal", shells() == shellCount + 1 && browserTabs() == tabCount, "terminals \(shellCount) to \(shells()), browser tabs \(tabCount) to \(browserTabs())")

        await printMenus("Terminal")
        print("shortcut failures \(shortcutFailures)")
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(shortcutFailures == 0 ? 0 : 1)
    }

    static func captureShortcutsFiles(store: Store, model: ReviewModel) async {
        guard let window = NSApp.windows.first(where: { $0.contentViewController != nil && $0.isVisible }) else { fail("-snapshotShortcutsFiles found no window") }

        makeKeyForProbe(window)

        let sessions = store.tabs.count
        let openFiles = model.tabs.count
        await press("w", keyCode: 13, in: window, store: store)
        report("cmd-w in Files", store.shownPane == .files && model.tabs.count == openFiles - 1 && store.tabs.count == sessions, "pane \(store.shownPane?.rawValue ?? "-"), file tabs \(openFiles) to \(model.tabs.count), tabs \(sessions) to \(store.tabs.count)")

        let shells = store.tabs.count(where: { $0.kind == .shell })
        await press("t", keyCode: 17, in: window, store: store)
        report("cmd-t in Files", store.tabs.count(where: { $0.kind == .shell }) == shells + 1, "terminals \(shells) to \(store.tabs.count(where: { $0.kind == .shell }))")

        print("shortcut failures \(shortcutFailures)")
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(shortcutFailures == 0 ? 0 : 1)
    }
}
#endif
