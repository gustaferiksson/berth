#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import ObjectiveC

extension Snapshot {
    static func probeLauncherFocus(store: Store, window: NSWindow) async {
        guard UserDefaults.standard.bool(forKey: "snapshotLauncherFocus") else { return }

        let name = { (responder: NSResponder?) in responder.map { "\(type(of: $0))" } ?? "nil" }
        let isField = { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let text = UserDefaults.standard.string(forKey: "snapshotLauncherFocusType") ?? "context kl"
        let codes: [Character: UInt16] = ["c": 8, "o": 31, "n": 45, "t": 17, "e": 14, "x": 7, "k": 40, "l": 37, " ": 49]
        let entries: [(label: String, open: () -> Void)] = [
            ("New Session", { AppAction.newSession.perform(on: store) }),
            ("Pull Requests", { AppAction.pullRequests.perform(on: store) }),
            ("Palette then New Session", { store.launcherMode = .palette; AppAction.newSession.perform(on: store) }),
        ]
        var failures = 0
        let keyWindow: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        let isKey: @convention(block) (NSWindow) -> Bool = { $0 === window }
        method_setImplementation(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow))!, imp_implementationWithBlock(keyWindow))
        method_setImplementation(class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow))!, imp_implementationWithBlock(isKey))

        try? await Task.sleep(for: .seconds(1))
        if !store.canShowConversation, let view = store.tabs.first(where: { $0.id == store.selectedTabID })?.terminal.attachedPlatformView { window.makeFirstResponder(view) }
        for (index, entry) in entries.enumerated() {
            let before = name(window.firstResponder)
            var transitions: [String] = []
            let observation = window.observe(\.firstResponder, options: [.old, .new]) { _, change in
                transitions.append(name(change.newValue.flatMap(\.self)))
            }

            entry.open()
            try? await Task.sleep(for: .milliseconds(150))
            store.conversationFocusRequests += 1
            try? await Task.sleep(for: .milliseconds(150))
            for character in text {
                guard let code = codes[character], let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: String(character), charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: code) else { continue }

                window.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(15))
            }
            try? await Task.sleep(for: .seconds(1))
            observation.invalidate()
            let editor = window.firstResponder as? NSTextView
            let lineHeight = editor?.font.map { $0.ascender - $0.descender + $0.leading } ?? 0
            let passed = isField() && store.probeLauncherQuery == text && (editor?.frame.height ?? 0) >= lineHeight
            failures += passed ? 0 : 1
            print("launcher focus \(entry.label) \(passed ? "PASS" : "FAIL"): before \(before), responders \(transitions), query \(store.probeLauncherQuery.debugDescription), field height \(editor?.frame.height ?? 0) for line height \(lineHeight)")
            guard index < entries.count - 1 else { break }

            store.launcherMode = nil
            try? await Task.sleep(for: .milliseconds(500))
            print("launcher focus after close: first responder \(name(window.firstResponder))")
        }
        print("launcher focus probe \(failures == 0 ? "PASS" : "FAIL"): \(failures) of \(entries.count) opens failed")
        await probeLauncherReclaim(store: store, window: window)
    }

    private static func probeLauncherReclaim(store: Store, window: NSWindow) async {
        let name = { (responder: NSResponder?) in responder.map { "\(type(of: $0))" } ?? "nil" }
        let isField = { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        window.identifier = NSUserInterfaceItemIdentifier("main-snapshot")
        var failures = 0
        var cases = 0

        store.launcherMode = nil
        for tab in store.tabs where tab.parentTabID == nil {
            for racing in [false, true] {
                cases += 1
                store.selectedTabID = tab.id
                try? await Task.sleep(for: .milliseconds(500))
                let surface = tab.terminal.attachedPlatformView
                if store.showsConversation(tab) {
                    store.conversationFocusRequests += 1
                    try? await Task.sleep(for: .milliseconds(300))
                } else if let surface {
                    window.makeFirstResponder(surface)
                }
                let previous = window.firstResponder
                var transitions: [String] = []
                let observation = window.observe(\.firstResponder, options: [.new]) { _, change in
                    transitions.append(change.newValue.flatMap(\.self).map { "\(type(of: $0))" } ?? "nil")
                }
                if racing { tab.terminal.requestFocus() }
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45) else { continue }

                NSApp.sendEvent(event)
                let opened = name(window.firstResponder)
                try? await Task.sleep(for: .milliseconds(500))
                let half = name(window.firstResponder)
                let halfIsField = isField()
                try? await Task.sleep(for: .milliseconds(1500))
                observation.invalidate()
                let passed = halfIsField && isField() && store.launcherMode == .newSession
                failures += passed ? 0 : 1
                print("launcher reclaim \(passed ? "PASS" : "FAIL") \(tab.kind) tab, focused first \(name(previous)), pending focus request \(racing): after open \(opened), after 0.5 s \(half), after 2 s \(name(window.firstResponder)), responders \(transitions), launcher \(String(describing: store.launcherMode))")
                store.launcherMode = nil
                try? await Task.sleep(for: .milliseconds(500))
                let returned = window.firstResponder === previous
                failures += returned ? 0 : 1
                print("launcher reclaim close returns focus \(returned ? "PASS" : "FAIL"): \(name(window.firstResponder))")
            }
        }
        print("launcher reclaim probe \(failures == 0 ? "PASS" : "FAIL"): \(failures) failures in \(cases) opens")
    }
}
#endif
