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
        if let offset = UserDefaults.standard.object(forKey: "settingsScroll") as? String, let y = Double(offset) {
            func scrollViews(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
            for scrollView in scrollViews(window.contentView ?? NSView()) {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
        if UserDefaults.standard.bool(forKey: "snapshotRowLayoutProbe") { probeRowLayout() }
        print("terminal overrides: issue \(GhosttyConfig.overrideIssue ?? "none"), font-size \(GhosttyConfig.appliedValues["font-size"] ?? "unset"), theme \(GhosttyConfig.themeName ?? "unset")")
        if let sheet = window.attachedSheet, let sheetImage = image(of: sheet) {
            let sheetOutput = output.deletingPathExtension().appendingPathExtension("sheet.png")
            try? NSBitmapImageRep(cgImage: sheetImage).representation(using: .png, properties: [:])?.write(to: sheetOutput)
        }
        guard let image = image(of: window) else { exit(1) }

        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output)
        exit(0)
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

    private static func probeRowLayout() {
        var layout = SessionRowLayout.standard
        print("row layout start \(layout.json)")
        let drops: [(String, SessionRowSlot?, Int)] = [
            ("repository", .above, 0), ("age", .above, 1), ("branch", .below, 0), ("lastActivity", .below, 0),
            ("space", .above, 1), ("space", .above, 1), ("status", .above, 0), ("above:0", .title, 3),
            ("title:0", .above, 0), ("title", .below, 0), ("bogus", .title, 0),
        ]
        for (payload, slot, index) in drops {
            let accepted = layout.drop(payload, to: slot, at: index)
            print("row layout drop \(payload) to \(slot?.rawValue ?? "palette") at \(index) accepted \(accepted) -> \(layout.json) unplaced \(layout.unplaced.map(\.rawValue))")
        }
        print("row layout lenient \(SessionRowLayout(json: #"{"above":["repository","bogus","repository"],"title":["age","repository"]}"#).json)")
        print("row layout corrupt \(SessionRowLayout(json: "{").json == SessionRowLayout.standard.json)")
        for legacy in ["single", "repository", "activity", "both"] { print("row layout legacy \(legacy) \(SessionRowLayout(legacySecondaryLine: legacy).json)") }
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

    // cacheDisplay skips Liquid Glass; CGWindowListCreateImage is SDK-obsoleted but still exported and captures own windows without Screen Recording.
    private static func image(of window: NSWindow) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }

        let create = unsafeBitCast(symbol, to: CreateImage.self)
        return create(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])?.takeRetainedValue()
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
