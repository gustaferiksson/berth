#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import os

extension Snapshot {
    static func probeLauncherDelete(store: Store, window: NSWindow) async {
        guard UserDefaults.standard.bool(forKey: "snapshotLauncherDelete") else { return }

        let name = { (responder: NSResponder?) in responder.map { "\(type(of: $0))" } ?? "nil" }
        let isField = { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let rounds = max(UserDefaults.standard.integer(forKey: "snapshotLauncherDeleteRounds"), 1)
        let codes: [Character: UInt16] = ["a": 0, "b": 11, "c": 8, "t": 17, "\u{7F}": 51]
        let type = { (text: String) in
            for character in text {
                guard let code = codes[character], let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: String(character), charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: code) else { continue }

                NSApp.sendEvent(event)
            }
        }
        let shortcut = { (characters: String, keyCode: UInt16, flags: NSEvent.ModifierFlags) in
            _ = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode).map(NSApp.sendEvent)
        }
        let targets: [(label: String, view: NSView?)] = [
            ("terminal", store.tabs.first { $0.id == store.selectedTabID }?.terminal.attachedPlatformView),
            ("review diff", reviewTextView(in: window.contentView)),
        ]
        let opens: [(label: String, typed: String, open: () async -> Void)] = [
            ("new session by shortcut", "", { shortcut("n", 45, .command) }),
            ("new session with keys queued behind it", "ct", {
                shortcut("n", 45, .command)
                type("ct")
            }),
            ("new session then diff takes focus", "", {
                shortcut("n", 45, .command)
                try? await Task.sleep(for: .milliseconds(300))
                store.reviewModel?.focusesEditor = true
            }),
            ("search", "", { AppAction.searchSessions.perform(on: store) }),
            ("search by shortcut", "", { shortcut("f", 3, [.command, .shift]) }),
            ("search from palette", "", {
                AppAction.commandPalette.perform(on: store)
                try? await Task.sleep(for: .milliseconds(300))
                AppAction.searchSessions.perform(on: store)
            }),
            ("search then diff takes focus", "", {
                AppAction.searchSessions.perform(on: store)
                try? await Task.sleep(for: .milliseconds(300))
                store.reviewModel?.focusesEditor = true
            }),
            ("search, typing, then diff takes focus", "ab", {
                AppAction.searchSessions.perform(on: store)
                try? await Task.sleep(for: .milliseconds(300))
                type("ab")
                store.reviewModel?.focusesEditor = true
                try? await Task.sleep(for: .milliseconds(300))
            }),
            ("pull requests", "", { AppAction.pullRequests.perform(on: store) }),
            ("issues", "", { store.launcherMode = .issues }),
            ("palette by shortcut", "", { shortcut("k", 40, .command) }),
        ]
        var failures = 0
        var cases = 0
        forceKeyWindow(window)
        window.identifier = NSUserInterfaceItemIdentifier("main-snapshot")

        try? await Task.sleep(for: .seconds(1))
        for target in targets {
            guard let view = target.view else {
                print("launcher delete SKIP \(target.label): no view")
                continue
            }

            for entry in opens {
                var passes = 0
                for _ in 0..<rounds {
                    cases += 1
                    store.launcherMode = nil
                    try? await Task.sleep(for: .milliseconds(300))
                    window.makeFirstResponder(view)
                    store.probeLauncherQuery = ""
                    let before = name(window.firstResponder)

                    await entry.open()
                    try? await Task.sleep(for: .milliseconds(150))
                    type("abc\u{7F}")
                    let expected = entry.typed + "ab"
                    await settle { isField() && store.probeLauncherQuery == expected }
                    let passed = isField() && store.probeLauncherQuery == expected
                    passes += passed ? 1 : 0
                    if !passed { print("launcher delete FAIL \(entry.label) from \(target.label): before \(before), launcher \(store.launcherMode.map { "\($0)" } ?? "closed"), first responder \(name(window.firstResponder)), query \(store.probeLauncherQuery.debugDescription) for \(expected.debugDescription), pending \(store.launcherQuery.debugDescription)") }
                }
                failures += rounds - passes
                print("launcher delete \(passes == rounds ? "PASS" : "FAIL") \(entry.label) from \(target.label): \(passes) of \(rounds)")
            }
        }
        store.launcherMode = nil
        try? await Task.sleep(for: .milliseconds(300))
        print("launcher delete probe \(failures == 0 ? "PASS" : "FAIL"): \(failures) failures in \(cases) opens")
    }

    private static func reviewTextView(in view: NSView?) -> ReviewTextView? {
        guard let view else { return nil }

        return view as? ReviewTextView ?? view.subviews.lazy.compactMap { reviewTextView(in: $0) }.first
    }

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
        forceKeyWindow(window)

        try? await Task.sleep(for: .seconds(1))
        if !store.canShowConversation, let view = store.tabs.first(where: { $0.id == store.selectedTabID })?.terminal.attachedPlatformView { window.makeFirstResponder(view) }
        for (index, entry) in entries.enumerated() {
            let before = name(window.firstResponder)
            let transitions = OSAllocatedUnfairLock(initialState: [String]())
            let observation = window.observe(\.firstResponder, options: [.old, .new]) { _, change in
                let responder = change.newValue.flatMap(\.self).map { "\(type(of: $0))" } ?? "nil"
                transitions.withLock { $0.append(responder) }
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
            await settle { isField() && store.probeLauncherQuery == text }
            observation.invalidate()
            let editor = window.firstResponder as? NSTextView
            let lineHeight = editor?.font.map { $0.ascender - $0.descender + $0.leading } ?? 0
            let passed = isField() && store.probeLauncherQuery == text && (editor?.frame.height ?? 0) >= lineHeight
            failures += passed ? 0 : 1
            let responders = transitions.withLock { $0 }
            print("launcher focus \(entry.label) \(passed ? "PASS" : "FAIL"): before \(before), responders \(responders), query \(store.probeLauncherQuery.debugDescription), field height \(editor?.frame.height ?? 0) for line height \(lineHeight)")
            guard index < entries.count - 1 else { break }

            store.launcherMode = nil
            try? await Task.sleep(for: .milliseconds(500))
            print("launcher focus after close: first responder \(name(window.firstResponder))")
        }
        print("launcher focus probe \(failures == 0 ? "PASS" : "FAIL"): \(failures) of \(entries.count) opens failed")
        await probeLauncherReclaim(store: store, window: window)
        await probeLauncherTyping(store: store, window: window)
    }

    private static func probeLauncherTyping(store: Store, window: NSWindow) async {
        let name = { (responder: NSResponder?) in responder.map { "\(type(of: $0))" } ?? "nil" }
        let hiddenSessionResponders = ["ComposerTextView", "VisibleDropTerminalView", "ConversationTextView"]
        let typed = "ctx"
        let codes: [Character: UInt16] = ["c": 8, "t": 17, "x": 7]
        var failures = 0
        var cases = 0

        for tab in store.tabs where tab.parentTabID == nil {
            for delay in [nil, 1, 16, 50, 100] as [Int?] {
                cases += 1
                store.launcherMode = nil
                store.selectedTabID = tab.id
                store.conversationModels[tab.id]?.setText("")
                try? await Task.sleep(for: .milliseconds(500))
                if store.showsConversation(tab) {
                    store.conversationFocusRequests += 1
                    await settle { window.firstResponder is ComposerTextView || store.isConversationTranscriptFocused }
                } else if let surface = tab.terminal.attachedPlatformView {
                    window.makeFirstResponder(surface)
                }
                let previous = name(window.firstResponder)
                guard let open = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45) else { continue }

                NSApp.sendEvent(open)
                if let delay { try? await Task.sleep(for: .milliseconds(delay)) }
                let typingInto = name(window.firstResponder)
                for character in typed {
                    guard let code = codes[character], let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: String(character), charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: code) else { continue }

                    NSApp.sendEvent(event)
                }
                await settle { (window.firstResponder as? NSTextView)?.isFieldEditor == true && store.launcherMode == .newSession && store.probeLauncherQuery == typed }
                let isField = (window.firstResponder as? NSTextView)?.isFieldEditor == true
                let draft = store.conversationModels[tab.id]?.draft.text ?? ""
                let holdsFocus = isField && store.launcherMode == .newSession
                let passed = holdsFocus && store.probeLauncherQuery == typed
                failures += passed ? 0 : 1
                let verdict = passed ? "PASS" : holdsFocus ? "FAIL late focus" : "FAIL focus stolen"
                print("launcher typing \(verdict) \(tab.kind) tab, focused first \(previous), typed \(delay.map { "\($0) ms" } ?? "in the same turn") after open into \(typingInto): settled first responder \(name(window.firstResponder)), pending \(store.launcherQuery.debugDescription), query \(store.probeLauncherQuery.debugDescription), composer draft \(draft.debugDescription)")
            }
        }
        store.launcherMode = nil
        try? await Task.sleep(for: .milliseconds(500))
        print("launcher typing probe \(failures == 0 ? "PASS" : "FAIL"): \(failures) failures in \(cases) opens")
        guard store.sidebarSegment.itemKind != nil else { return }

        store.conversationFocusRequests += 1
        store.focusSelected()
        try? await Task.sleep(for: .milliseconds(500))
        let responder = name(window.firstResponder)
        print("launcher hidden session focus \(hiddenSessionResponders.contains(responder) ? "FAIL" : "PASS"): first responder \(responder) while \(store.sidebarSegment) shows")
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
                    await settle { window.firstResponder is ComposerTextView || store.isConversationTranscriptFocused }
                } else if let surface {
                    window.makeFirstResponder(surface)
                }
                let previous = window.firstResponder
                let transitions = OSAllocatedUnfairLock(initialState: [String]())
                let observation = window.observe(\.firstResponder, options: [.new]) { _, change in
                    let responder = change.newValue.flatMap(\.self).map { "\(type(of: $0))" } ?? "nil"
                    transitions.withLock { $0.append(responder) }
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
                let responders = transitions.withLock { $0 }
                print("launcher reclaim \(passed ? "PASS" : "FAIL") \(tab.kind) tab, focused first \(name(previous)), pending focus request \(racing): after open \(opened), after 0.5 s \(half), after 2 s \(name(window.firstResponder)), responders \(responders), launcher \(String(describing: store.launcherMode))")
                store.launcherMode = nil
                await settle { window.firstResponder === previous }
                let returned = window.firstResponder === previous
                failures += returned ? 0 : 1
                print("launcher reclaim close returns focus \(returned ? "PASS" : "FAIL"): \(name(window.firstResponder))")
            }
        }
        print("launcher reclaim probe \(failures == 0 ? "PASS" : "FAIL"): \(failures) failures in \(cases) opens")
    }
}
#endif
