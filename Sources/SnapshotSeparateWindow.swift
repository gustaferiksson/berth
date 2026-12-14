#if DEBUG
import AppKit
import BerthCore
import GhosttyTerminal

extension Snapshot {
    static let probesSeparateWindow = output != nil && UserDefaults.standard.bool(forKey: "snapshotSeparateWindow")

    static func captureSeparateWindow(store: Store, window: NSWindow, output: URL) async {
        var failures = 0
        func check(_ name: String, _ passed: Bool) {
            print("separate window \(name) \(passed ? "PASS" : "FAIL")")
            if !passed { failures += 1 }
        }
        func save(_ image: CGImage?, _ suffix: String) {
            guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("separate window save \(suffix) FAIL") }

            try? png.write(to: URL(fileURLWithPath: output.path + suffix))
        }

        window.identifier = NSUserInterfaceItemIdentifier("main-snapshot")
        try? await Task.sleep(for: .seconds(2))
        guard let tab = store.tabs.first(where: { $0.id == store.mainTabID }), tab.terminal.attachedPlatformView != nil, tab.terminal.surface != nil else { fail("no selected tab with a live terminal surface to move") }

        weak let view = tab.terminal.attachedPlatformView
        weak let surface = tab.terminal.surface

        if !store.tabs.contains(where: { $0.id != tab.id && $0.parentTabID == nil }) { store.openShell(cwd: tab.cwd) }
        guard let other = store.tabs.first(where: { $0.id != tab.id && $0.parentTabID == nil }) else { fail("no second tab for the main window") }

        for _ in 0..<50 where store.showsConversation(tab) && store.conversationModels[tab.id] == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let isConversation = store.showsConversation(tab)
        let isShown = { isConversation ? store.presentation(of: tab.id).showsConversation && store.conversationModels[tab.id] != nil : tab.terminal.isSurfaceVisible }
        print("separate window moving a \(tab.kind) tab (\(tab.agent.name)), conversation \(isConversation)")
        store.activate(.tab(other.id))
        try? await Task.sleep(for: .milliseconds(500))
        store.openInSeparateWindow(.tab(tab.id))
        try? await Task.sleep(for: .seconds(1.5))
        guard let separate = store.separateWindows[tab.id] else { fail("the tab did not move to a separate window") }

        check("keeps the same terminal view", view != nil && tab.terminal.attachedPlatformView === view)
        check("puts the terminal view in the separate window", view?.window === separate.window)
        check("keeps the same surface", tab.terminal.surface === surface)
        check("floats by default", separate.window.level == .floating && separate.window.collectionBehavior.contains(.canJoinAllSpaces))
        check(isConversation ? "shows the conversation in the window" : "shows the surface in the window", isShown())
        check("counts the session as viewed", tab.sessionID.flatMap { store.sessionsByID[$0] }.map { !store.isUnread($0) } ?? true)

        store.activate(.tab(other.id))
        try? await Task.sleep(for: .milliseconds(500))
        check("stays shown while the main window selects another tab", isShown())
        check("the main window shows the other tab", other.terminal.isSurfaceVisible || store.presentation(of: other.id).showsConversation)
        store.separateWindowBecameKey(tab.id)
        check("selection follows the separate window", store.mainTabID == tab.id)
        store.hideSessionPanel()
        store.mainWindowBecameKey()
        check("the main window gets its tab back", store.mainTabID == other.id)
        store.separateWindowBecameKey(tab.id)
        store.showReviewPane(.changes)
        if store.shownPane != nil {
            store.mainWindowBecameKey()
            check("the main window keeps the session while its column is open", store.mainTabID == tab.id)
            store.hideSessionPanel()
        }
        store.mainWindowBecameKey()

        separate.floats = false
        check("Float on Top off sets the normal level", separate.window.level == .normal)
        separate.floats = true
        AppAction.openInSeparateWindow.perform(on: store)
        try? await Task.sleep(for: .milliseconds(500))
        check("the action moves the main window's tab too", store.separateWindows[other.id] != nil)
        store.separateWindows[other.id]?.window.performClose(nil)
        try? await Task.sleep(for: .milliseconds(500))
        store.activate(.tab(tab.id))
        try? await Task.sleep(for: .seconds(1))
        let main = image(of: window)
        let floating = image(of: separate.window)
        save(main, "")
        save(floating, ".separate.png")
        save(composite(floating, over: main), ".both.png")

        separate.window.performClose(nil)
        try? await Task.sleep(for: .seconds(1))
        check("closing the window returns the tab", store.separateWindows.isEmpty && store.tabs.contains { $0.id == tab.id })
        check("returns the same terminal view to the main window", view != nil && tab.terminal.attachedPlatformView === view && view?.window === window)
        check("keeps the same surface after returning", tab.terminal.surface === surface)
        check(isConversation ? "shows the conversation in the main window" : "shows the surface in the main window", isShown())
        if !isConversation {
            let starts = (try? String(contentsOfFile: NSTemporaryDirectory() + "berth-shell-starts", encoding: .utf8))?.split(separator: "\n").count
            check("starts no second shell", starts.map { $0 <= 1 } ?? true)
        }
        save(image(of: window), ".back.png")

        store.openInSeparateWindow(.tab(tab.id))
        try? await Task.sleep(for: .seconds(1.5))
        weak let separateRef = store.separateWindows[tab.id]
        weak let windowRef = store.separateWindows[tab.id]?.window
        store.close(tab.id)
        try? await Task.sleep(for: .seconds(3))
        check("closing the tab frees its window and view", store.separateWindows.isEmpty && separateRef == nil && windowRef == nil && view == nil)
        ProcessAncestry.hangUpDescendants()
        exit(failures == 0 ? 0 : 1)
    }

    private static func composite(_ top: CGImage?, over base: CGImage?) -> CGImage? {
        guard let top, let base, let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        let inset = base.width / 40
        let width = min(top.width, base.width - 2 * inset)
        let height = top.height * width / top.width
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        context.setShadow(offset: .zero, blur: CGFloat(inset), color: CGColor(gray: 0, alpha: 0.6))
        context.draw(top, in: CGRect(x: base.width - width - inset, y: inset, width: width, height: height))
        return context.makeImage()
    }
}
#endif
