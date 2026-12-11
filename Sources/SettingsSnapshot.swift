#if DEBUG
import AppKit
import BerthCore

@MainActor
enum SettingsSnapshot {
    nonisolated static let output = UserDefaults.standard.string(forKey: "settingsSnapshot").map { URL(filePath: $0) }

    static func capture(to output: URL) async {
        NSApp.setActivationPolicy(.accessory)
        SnapshotThemes.applyAppearance()
        keepWindowsOffScreen()
        if UserDefaults.standard.bool(forKey: "snapshotSettingsExtensions") { addExtensionFixtures() }
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," })
        else { exit(1) }

        menu.performActionForItem(at: index)
        let window = await settingsWindow()
        guard !NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) else {
            window.orderOut(nil)
            exit(1)
        }

        try? await Task.sleep(for: .seconds(1.5))
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "settingsCheckIndex") { await checkIndex(in: window) }
        if let query = defaults.string(forKey: "settingsSearch") {
            await press(query.map(String.init), in: window)
            await press((defaults.string(forKey: "settingsSearchKeys") ?? "").split(separator: " ").map(String.init), in: window)
            try? await Task.sleep(for: .seconds(0.5))
        }
        if let id = defaults.string(forKey: "settingsReveal").flatMap(SettingID.init(rawValue:)) {
            SettingsNavigation.shown?.open(id)
            try? await Task.sleep(for: .seconds(1))
        }
        if let offset = defaults.object(forKey: "settingsScroll") as? String, let y = Double(offset) {
            func scrollViews(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
            for scrollView in scrollViews(window.contentView ?? NSView()) where !(scrollView.documentView is NSTableView) {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
        print("terminal overrides: issue \(GhosttyConfig.overrideIssue ?? "none"), font-size \(GhosttyConfig.appliedValues["font-size"] ?? "unset"), theme \(GhosttyConfig.themeName ?? "unset")")
        if let sheet = window.attachedSheet, let sheetImage = image(of: sheet) {
            let sheetOutput = output.deletingPathExtension().appendingPathExtension("sheet.png")
            try? NSBitmapImageRep(cgImage: sheetImage).representation(using: .png, properties: [:])?.write(to: sheetOutput)
        }
        guard let image = image(of: window) else { exit(1) }

        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output)
        exit(0)
    }

    private static func press(_ keys: [String], in window: NSWindow) async {
        guard !keys.isEmpty else { return }

        func searchField(_ view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(searchField).first }
        if let field = searchField(window.contentView?.superview ?? NSView()), (window.firstResponder as? NSTextView)?.delegate as? NSSearchField !== field { window.makeFirstResponder(field) }
        let special: [String: (characters: String, keyCode: UInt16, flags: NSEvent.ModifierFlags)] = [
            "down": (String(UnicodeScalar(NSDownArrowFunctionKey)!), 125, [.numericPad, .function]),
            "up": (String(UnicodeScalar(NSUpArrowFunctionKey)!), 126, [.numericPad, .function]),
            "return": ("\r", 36, []),
            "esc": ("\u{1B}", 53, []),
        ]
        for key in keys {
            let stroke = special[key] ?? (key, 0, [])
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: stroke.flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: stroke.characters, charactersIgnoringModifiers: stroke.characters, isARepeat: false, keyCode: stroke.keyCode) else { continue }

            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private static func checkIndex(in window: NSWindow) async -> Never {
        guard let navigation = SettingsNavigation.shown else {
            print("FAIL settings navigation never appeared")
            exit(1)
        }

        let first = SettingsIndex.page(navigation.page)
        let expected = first.parent ?? first.id
        var failures = await clickToolbar("Back", in: window) && navigation.page == expected ? [] : ["Back on opening \(first.id) went to \(navigation.page), expected \(expected)"]
        for location in SettingsIndex.locations {
            let id = location.entry.id
            navigation.litRows = []
            navigation.open(id)
            try? await Task.sleep(for: .milliseconds(900))
            failures += problems(revealing: id, in: navigation)
        }
        failures += await keyboardProblems(in: window, navigation: navigation)
        failures += await historyProblems(in: window, navigation: navigation)
        for failure in failures {
            print("FAIL \(failure)")
        }
        print("settings index: \(SettingsIndex.locations.count) entries, \(failures.count) failed")
        exit(failures.isEmpty ? 0 : 1)
    }

    private static func problems(revealing id: SettingID, in navigation: SettingsNavigation) -> [String] {
        let leaf = SettingsIndex.location(of: id).page.id
        guard navigation.page == leaf else { return ["\(id) opened \(navigation.page), not its page \(leaf)"] }
        guard let target = navigation.highlighted else { return ["\(id) highlighted nothing"] }
        guard sequence(first: id, next: { SettingsIndex.entry($0).gate }).contains(target) else { return ["\(id) highlighted \(target), which is neither the row nor its gate"] }
        guard let frame = navigation.rowFrames[target] else { return ["\(id) landed on \(target), which did not render"] }

        let bound = navigation.boundKeys[target] ?? "nothing"
        let declared = SettingsIndex.entry(target).key ?? ""
        return [
            navigation.visibleFrame.insetBy(dx: -1, dy: -1).contains(frame) ? nil : "\(id) landed on \(target) at \(frame), outside the visible \(navigation.visibleFrame)",
            navigation.litRows.contains(target) ? nil : "\(id) landed on \(target), which never drew its highlight",
            bound == declared ? nil : "\(target) binds \"\(bound)\" but the index declares \"\(declared)\"",
        ].compactMap(\.self)
    }

    private static func keyboardProblems(in window: NSWindow, navigation: SettingsNavigation) async -> [String] {
        let hits = SettingsSearch.results(for: "transp").map(\.id)
        guard hits.count >= 2 else { return ["transp finds \(hits), the keyboard check needs two results"] }

        navigation.query = ""
        await press(["t", "r", "a", "n", "s", "p"], in: window)
        let typed = navigation.query
        let first = navigation.highlightedResult
        await press(["down"], in: window)
        let second = navigation.highlightedResult
        await press(["up", "return"], in: window)
        try? await Task.sleep(for: .milliseconds(900))
        let opened = navigation.highlighted
        let openedPage = navigation.page
        await press(["esc"], in: window)
        let cleared = navigation.query
        let clicked = await clickTopResult(of: "font", in: window, navigation: navigation)
        return [
            typed == "transp" ? nil : "typing transp left the query \"\(typed)\"",
            first == hits[0] ? nil : "transp highlighted \(first.map(\.rawValue) ?? "nothing") first, expected \(hits[0])",
            second == hits[1] ? nil : "down highlighted \(second.map(\.rawValue) ?? "nothing"), expected \(hits[1])",
            opened == hits[0] && openedPage == .appearance ? nil : "up and return opened \(opened.map(\.rawValue) ?? "nothing") on \(openedPage), expected \(hits[0])",
            cleared.isEmpty ? nil : "esc left the query \"\(cleared)\"",
            clicked,
        ].compactMap(\.self)
    }

    private static func clickTopResult(of query: String, in window: NSWindow, navigation: SettingsNavigation) async -> String? {
        await press(query.map(String.init), in: window)
        func outline(_ view: NSView) -> NSOutlineView? { view as? NSOutlineView ?? view.subviews.lazy.compactMap(outline).first }
        guard let top = SettingsSearch.results(for: query).first?.id, let table = outline(window.contentView ?? NSView()), table.numberOfRows > 1 else { return "no results list to click for \(query)" }

        let before = navigation.reveal?.serial ?? 0
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try? await Task.sleep(for: .milliseconds(900))
        guard (navigation.reveal?.serial ?? 0) > before, navigation.reveal?.id == top, navigation.highlighted == top else { return "clicking the top \(query) result opened \(navigation.reveal.map(\.id.rawValue) ?? "nothing"), expected \(top)" }

        return nil
    }

    private static func historyProblems(in window: NSWindow, navigation: SettingsNavigation) async -> [String] {
        await press(["esc"], in: window)
        let start = navigation.page
        let query = start == .codex ? "push" : "codex"
        await press(query.map(String.init) + ["return"], in: window)
        try? await Task.sleep(for: .milliseconds(900))
        let end = navigation.page
        guard end != start else { return ["\(query) and return stayed on \(start)"] }
        guard await clickToolbar("Forward", in: window), navigation.page == end else { return ["Forward right after opening a result left \(end) for \(navigation.page)"] }
        guard await clickToolbar("Back", in: window) else { return ["no Back button among the toolbar items"] }

        let afterBack = navigation.page
        _ = await clickToolbar("Forward", in: window)
        let afterForward = navigation.page
        let drill = await drillProblems(in: window, navigation: navigation)
        return [
            afterBack == start ? nil : "Back went to \(afterBack), expected \(start)",
            afterForward == end ? nil : "Forward went to \(afterForward), expected \(end)",
        ].compactMap(\.self) + drill
    }

    private static func drillProblems(in window: NSWindow, navigation: SettingsNavigation) async -> [String] {
        await press(["esc"], in: window)
        navigation.go(to: .agents)
        try? await Task.sleep(for: .milliseconds(600))
        guard let link = navigation.linkFrames[.claude], let content = window.contentView else { return ["Agents shows no Claude row"] }

        await click(content.convert(link, to: nil), in: window)
        return navigation.page == .claude ? [] : ["clicking the Claude row on Agents left \(navigation.page)"]
    }

    private static func clickToolbar(_ label: String, in window: NSWindow) async -> Bool {
        let items = (window.toolbar?.items ?? []).flatMap { ($0 as? NSToolbarItemGroup)?.subitems ?? [$0] }
        guard let view = items.first(where: { $0.label == label })?.view else { return false }

        await click(view.convert(view.bounds, to: nil), in: window)
        return true
    }

    private static func click(_ rect: NSRect, in window: NSWindow) async {
        let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
            NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.midX, y: rect.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard events.count == 2 else { return }

        NSApp.postEvent(events[1], atStart: false)
        window.sendEvent(events[0])
        try? await Task.sleep(for: .milliseconds(700))
    }

    private static func addExtensionFixtures() {
        let extensions = Store.shared.browser.extensions
        let rows = [("Page Notes", true), ("Reader Mode", true), ("Tab Groups", false)]
        for (name, isEnabled) in rows {
            let id = extensions.add(BrowserExtensionSource(url: URL(filePath: "/snapshot/\(name)")), name: name)
            extensions.setEnabled(isEnabled, for: id)
            extensions.setPinned(name == "Page Notes", for: id)
        }
    }

    static func keepWindowsOffScreen() {
        let unconstrained: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, frame, _ in frame }
        let noAutosave: @convention(block) (NSWindow, String) -> Bool = { _, _ in true }
        for (selector, block) in [(#selector(NSWindow.constrainFrameRect(_:to:)), unconstrained as Any), (#selector(NSWindow.setFrameAutosaveName(_:)), noAutosave as Any)] {
            guard let method = class_getInstanceMethod(NSWindow.self, selector) else { continue }

            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        for (original, replacement) in [
            (#selector(NSWindow.makeKeyAndOrderFront(_:)), #selector(NSWindow.offscreenMakeKeyAndOrderFront(_:))),
            (#selector(NSWindow.orderFront(_:)), #selector(NSWindow.offscreenOrderFront(_:))),
            (#selector(NSWindow.orderFrontRegardless), #selector(NSWindow.offscreenOrderFrontRegardless)),
        ] {
            guard let originalMethod = class_getInstanceMethod(NSWindow.self, original),
                  let replacementMethod = class_getInstanceMethod(NSWindow.self, replacement)
            else { continue }

            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }

    private static func image(of window: NSWindow) -> CGImage? {
        Snapshot.image(of: window)
    }

    private static func settingsWindow() async -> NSWindow {
        while true {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.contains("Settings") == true }) { return window }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

fileprivate extension NSWindow {
    @objc func offscreenMakeKeyAndOrderFront(_ sender: Any?) {
        setFrameOrigin(NSPoint(x: -10_000, y: 0))
        offscreenMakeKeyAndOrderFront(sender)
    }

    @objc func offscreenOrderFront(_ sender: Any?) {
        setFrameOrigin(NSPoint(x: -10_000, y: 0))
        offscreenOrderFront(sender)
    }

    @objc func offscreenOrderFrontRegardless() {
        setFrameOrigin(NSPoint(x: -10_000, y: 0))
        offscreenOrderFrontRegardless()
    }
}
#endif
