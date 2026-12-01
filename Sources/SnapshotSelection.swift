#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func testConversationSelection(store: Store, tab: Tab, window: NSWindow, save: (String) -> Void) async {
        DispatchQueue.global().asyncAfter(deadline: .now() + 120) {
            print("select: FAIL timed out")
            exit(1)
        }
        let keyWindow: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        let isKey: @convention(block) (NSWindow) -> Bool = { $0 === window }
        method_setImplementation(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow))!, imp_implementationWithBlock(keyWindow))
        method_setImplementation(class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow))!, imp_implementationWithBlock(isKey))
        window.becomeKey()

        let mentions = UserDefaults.standard.string(forKey: "snapshotConversationMentions")
        let results = await heavyConversationTurns > 0
            ? [selectAllLoadedTurns(store: store, tab: tab, window: window), autoscrollUp(store: store, tab: tab, window: window)]
            : [dragAcrossItems(window: window, save: save), dragInCodeBlock(window: window, save: save), dragProseIntoCodeBlock(window: window), dragAcrossTurns(window: window), shiftClick(window: window), selectAllFixture(window: window), clickLink(window: window), reopen(store: store, window: window)]
            + (mentions == nil ? [] : [dragAcrossMentions(folder: mentions ?? "", window: window), dragFromMention(folder: mentions ?? "", window: window)])
        let passed = results.allSatisfy(\.self)
        print(passed ? "select: ALL PASS" : "select: FAILED")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }

    static func testConversationCursor(window: NSWindow) async {
        window.acceptsMouseMovedEvents = true
        await scrollSelectionFixture(window: window, toTop: false)
        guard let linked = await reply(containing: "Notes are in", in: window, revealing: true),
              let link = point(in: linked, before: "export docs"),
              let plain = point(in: linked, before: "Notes are in")
        else {
            print("cursor: FAIL fixture reply is not on screen")
            exit(1)
        }

        let steps: [(name: String, start: NSCursor, at: NSPoint, expected: NSCursor)] = [
            ("plain text after arrow", .arrow, plain, .iBeam),
            ("link", .iBeam, link, .pointingHand),
            ("plain text after link", .pointingHand, plain, .iBeam),
            ("plain text after a button hover", .pointingHand, link, .pointingHand),
            ("plain text again", .arrow, plain, .iBeam),
        ]
        var passed = true
        for step in steps {
            step.start.set()
            if let moved = NSEvent.mouseEvent(with: .mouseMoved, location: step.at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0),
               let view = window.contentView?.hitTest(window.contentView?.superview?.convert(step.at, from: nil) ?? step.at) {
                for area in view.trackingAreas {
                    guard let owner = area.owner as? NSResponder else { continue }

                    if area.options.contains(.mouseMoved) { owner.mouseMoved(with: moved) }
                    if area.options.contains(.cursorUpdate) { owner.cursorUpdate(with: moved) }
                }
            }
            let matches = NSCursor.current == step.expected
            passed = passed && matches
            print("cursor: \(step.name) \(matches ? "PASS" : "FAIL") current \(NSCursor.current === NSCursor.iBeam ? "iBeam" : NSCursor.current === NSCursor.pointingHand ? "pointingHand" : NSCursor.current === NSCursor.arrow ? "arrow" : "other")")
        }
        print(passed ? "cursor: ALL PASS" : "cursor: FAILED")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }

    private static func dragAcrossItems(window: NSWindow, save: (String) -> Void) async -> Bool {
        guard let first = await reply(containing: "I'll start with the export code", in: window, revealing: true),
              let last = await reply(containing: "Fixed. The export", in: window),
              let from = point(in: first, before: "export code"),
              let to = point(in: last, after: "UTC")
        else { return fail("drag", "fixture replies are not on screen") }

        await click(from: from, to: to, in: window)
        save(".selection.png")
        return check("drag", copied(), inOrder: ["export code and the CI log", "The date formatter has no fixed time zone", "formatter.timeZone = TimeZone", "UTC"], excluding: ["I'll start with the", "Why does the usage export"])
    }

    private static func dragAcrossMentions(folder: String, window: NSWindow) async -> Bool {
        await scrollSelectionFixture(window: window, toTop: false)
        guard let view = await reply(containing: "break down this video", in: window, revealing: true),
              let from = point(in: view, after: "has the rest."),
              let to = point(in: view, offset: 0, edge: \.minX)
        else { return fail("mentions", "fixture prompt is not on screen") }

        await click(from: from, to: to, in: window)
        return check("mentions", copied(), inOrder: mentionPhrases(folder: folder))
    }

    private static func dragFromMention(folder: String, window: NSWindow) async -> Bool {
        await scrollSelectionFixture(window: window, toTop: false)
        guard let view = await reply(containing: "break down this video", in: window, revealing: true),
              let from = point(in: view, offset: 0, edge: \.minX),
              let to = point(in: view, after: "has the rest.")
        else { return fail("mention drag", "fixture prompt is not on screen") }

        await click(from: from, to: to, in: window)
        return check("mention drag", copied(), inOrder: mentionPhrases(folder: folder))
    }

    private static func mentionPhrases(folder: String) -> [String] {
        ["@\(folder)/Screen Recording demo.mov break down", "@\(folder)/diagram.png", "@\(folder)/notes.txt", "@\(folder)/gone.pdf", "@\(folder)/Acme\\ STC, this is the email", "@\(folder)/Acme\\ STC/pricelists has the rest."]
    }

    private static func dragInCodeBlock(window: NSWindow, save: (String) -> Void) async -> Bool {
        guard let view = await reply(containing: "Fixed. The export", in: window, revealing: true),
              await reveal("fields.filter", in: view),
              let from = point(in: view, before: "fields.filter"),
              let to = point(in: view, after: "(name)).length")
        else { return fail("code drag", "fixture code block is not on screen") }

        await click(from: from, to: to, in: window)
        save(".code.png")
        let text = copied()
        guard check("code drag", text, inOrder: ["fields.filter((name) => !blank(name)).length"], excluding: ["const total", "formatter.timeZone", "```"]) else { return false }
        guard let selected = point(in: view, before: "fields.filter"), let plain = point(in: view, before: "values.size") else { return fail("code highlight", "points are not on screen") }

        let origin = view.convert(selected, from: nil)
        let colors = [origin.y, view.convert(plain, from: nil).y].map { pixel(in: view, at: NSPoint(x: origin.x, y: $0 - 8)) }
        print("select: code pixels selected \(String(describing: colors[0])) plain \(String(describing: colors[1]))")
        guard colors[0] != colors[1] else { return fail("code highlight", "selected code looks like unselected code") }

        print("select: code highlight PASS")
        return true
    }

    private static func dragProseIntoCodeBlock(window: NSWindow) async -> Bool {
        guard let view = await reply(containing: "Fixed. The export", in: window, revealing: true),
              await reveal("Nothing else", in: view),
              await reveal("const total", in: view),
              let from = point(in: view, before: "Nothing else"),
              let to = point(in: view, after: "const total")
        else { return fail("prose into code", "fixture reply is not on screen") }

        await click(from: from, to: to, in: window)
        return check("prose into code", copied(), inOrder: ["Nothing else reads the formatter", "formatter.timeZone = TimeZone(identifier: \"Europe/Stockholm\")", "const blank", "const total"], excluding: ["```", "= fields", "Both export tests pass"])
    }

    private static func reveal(_ text: String, in view: ConversationNSTextView) async -> Bool {
        let range = (view.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return false }

        view.scrollRangeToVisible(range)
        try? await Task.sleep(for: .milliseconds(300))
        return true
    }

    private static func pixel(in view: NSView, at point: NSPoint) -> NSColor? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }

        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        return rep.colorAt(x: Int(point.x * scale), y: Int((view.isFlipped ? point.y : view.bounds.height - point.y) * scale))
    }

    private static func dragAcrossTurns(window: NSWindow) async -> Bool {
        guard let first = await reply(containing: "Fixed. The export", in: window),
              let last = await reply(containing: "I'll add the column", in: window),
              let from = point(in: first, before: "passes now"),
              let to = point(in: last, after: "I'll add the column")
        else { return fail("drag across turns", "fixture replies are not on screen") }

        await click(from: from, to: to, in: window)
        return check("drag across turns", copied(), inOrder: ["passes now", "[Image #12] [Image #13]", "I'll add the column"], excluding: ["git log", "missing-dir", "then run both"])
    }

    private static func clickLink(window: NSWindow) async -> Bool {
        await scrollSelectionFixture(window: window, toTop: false)
        guard let view = await reply(containing: "Notes are in", in: window, revealing: true), let point = point(in: view, before: "export docs") else { return fail("link", "fixture reply is not on screen") }

        var opened: URL?
        view.openURL = { opened = $0 }
        await click(from: point, to: point, in: window)
        guard opened?.absoluteString == "https://example.com/docs/export" else { return fail("link", "opened \(opened?.absoluteString ?? "nothing")") }

        print("select: link PASS")
        return true
    }

    private static func autoscrollUp(store: Store, tab: Tab, window: NSWindow) async -> Bool {
        let replies = store.conversationModels[tab.id]?.turns.flatMap { turn in turn.parts.compactMap { part -> String? in if case let .reply(entry) = part { entry.text } else { nil } } } ?? []
        guard replies.count > 1,
              let previous = replies[replies.count - 2].firstMatch(of: /Ledger batch (\d+)/)?.1,
              let last = replies.last?.firstMatch(of: /Ledger batch (\d+)/)?.1,
              let view = await reply(containing: "Ledger batch \(last)", in: window),
              let start = point(in: view, before: "the exact input"),
              let scroll = view.enclosingScrollView
        else { return fail("autoscroll", "the last heavy reply is not on screen") }

        let top = scroll.convert(scroll.bounds, to: nil).maxY
        let before = scroll.contentView.bounds.minY
        await click(from: start, to: NSPoint(x: start.x, y: top + 60), in: window, holding: .seconds(2))
        let moved = abs(scroll.contentView.bounds.minY - before)
        print("select: autoscroll moved \(Int(moved)) pt")
        guard moved > 200 else { return fail("autoscroll", "the transcript did not scroll") }

        return check("autoscroll", copied(), inOrder: ["Ledger batch \(previous)\n", "Ledger batch \(last)\n", "so a later check can find"])
    }

    private static func reopen(store: Store, window: NSWindow) async -> Bool {
        AppAction.showTerminal.perform(on: store)
        try? await Task.sleep(for: .seconds(1))
        AppAction.showConversation.perform(on: store)
        try? await Task.sleep(for: .seconds(2))
        await scrollSelectionFixture(window: window, toTop: true)
        print("select: reopened the conversation")
        return await shiftClick(window: window)
    }

    private static func shiftClick(window: NSWindow) async -> Bool {
        guard let first = await reply(containing: "The date formatter has no fixed", in: window),
              let last = await reply(containing: "Fixed. The export", in: window),
              let from = point(in: first, before: "date formatter"),
              let to = point(in: last, after: "Both export")
        else { return fail("shift-click", "fixture replies are not on screen") }

        await click(from: from, to: from, in: window)
        await click(from: to, to: to, in: window, modifiers: .shift)
        return check("shift-click", copied(), inOrder: ["date formatter has no fixed", "Both export"], excluding: ["export code and the CI log"])
    }

    private static func selectAllFixture(window: NSWindow) async -> Bool {
        guard let view = await reply(containing: "Fixed. The export", in: window), let point = point(in: view, before: "Fixed.") else { return fail("select all", "fixture reply is not on screen") }

        await click(from: point, to: point, in: window)
        NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
        try? await Task.sleep(for: .milliseconds(300))
        return check("select all", copied(), inOrder: ["I'll start with the export code", "The date formatter has no fixed time zone", "Fixed. The export grouped rows", "The migration check is still running"])
    }

    private static func selectAllLoadedTurns(store: Store, tab: Tab, window: NSWindow) async -> Bool {
        let replies = store.conversationModels[tab.id]?.turns.flatMap { turn in turn.parts.compactMap { part -> String? in if case let .reply(entry) = part { entry.text } else { nil } } } ?? []
        guard let firstBatch = replies.first?.firstMatch(of: /Ledger batch (\d+)/)?.1,
              let lastBatch = replies.last?.firstMatch(of: /Ledger batch (\d+)/)?.1,
              let view = await reply(containing: "Ledger batch \(lastBatch)", in: window),
              let point = point(in: view, before: "the exact input")
        else { return fail("select all loaded turns", "the last heavy reply is not on screen") }

        await click(from: point, to: point, in: window)
        NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
        try? await Task.sleep(for: .milliseconds(300))
        return check("select all loaded turns", copied(), inOrder: ["Ledger batch \(firstBatch)\n", "Ledger batch \(lastBatch)\n"])
    }

    private static func textViews(in view: NSView) -> [ConversationNSTextView] {
        (view as? ConversationNSTextView).map { [$0] } ?? view.subviews.flatMap { textViews(in: $0) }
    }

    static func scrollSelectionFixture(window: NSWindow, toTop: Bool) async {
        guard let content = window.contentView,
              let scroll = textViews(in: content).lazy.compactMap(\.enclosingScrollView).first,
              let ends = scrollEndpoints(scroll)
        else { return }

        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: toTop ? ends.top : ends.bottom))
        scroll.reflectScrolledClipView(clip)
        try? await Task.sleep(for: .milliseconds(500))
    }

    static func reply(containing text: String, in window: NSWindow, revealing: Bool = false) async -> ConversationNSTextView? {
        guard let content = window.contentView, let view = textViews(in: content).first(where: { $0.string.contains(text) }) else { return nil }
        guard revealing else { return view.visibleRect.isEmpty ? nil : view }

        view.scrollToVisible(view.bounds)
        try? await Task.sleep(for: .milliseconds(500))
        return textViews(in: content).first { $0.string.contains(text) && !$0.visibleRect.isEmpty }
    }

    static func point(in view: ConversationNSTextView, before text: String) -> NSPoint? {
        let range = (view.string as NSString).range(of: text)
        return range.location == NSNotFound ? nil : point(in: view, offset: range.location, edge: \.minX)
    }

    private static func point(in view: ConversationNSTextView, after text: String) -> NSPoint? {
        let range = (view.string as NSString).range(of: text)
        return range.location == NSNotFound ? nil : point(in: view, offset: NSMaxRange(range) - 1, edge: \.maxX)
    }

    private static func point(in view: ConversationNSTextView, offset: Int, edge: KeyPath<NSRect, CGFloat>) -> NSPoint? {
        guard let manager = view.textLayoutManager,
              let storage = view.textContentStorage,
              let start = storage.location(storage.documentRange.location, offsetBy: offset),
              let end = storage.location(start, offsetBy: 1),
              let range = NSTextRange(location: start, end: end)
        else { return nil }

        manager.ensureLayout(for: range)
        var frame = NSRect.null
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, segment, _, _ in
            frame = segment
            return false
        }
        guard !frame.isNull, view.visibleRect.contains(NSPoint(x: frame.midX, y: frame.midY)) else { return nil }

        return view.convert(NSPoint(x: (frame[keyPath: edge] + frame.midX) / 2, y: frame.midY), to: nil)
    }

    private static func click(from start: NSPoint, to end: NSPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = [], holding: Duration = .zero) async {
        let steps = start == end ? 0 : 12
        let moves = steps == 0 ? [] : (1...steps).map { NSPoint(x: start.x + (end.x - start.x) * Double($0) / Double(steps), y: start.y + (end.y - start.y) * Double($0) / Double(steps)) }
        let event = { (type: NSEvent.EventType, point: NSPoint) in
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }
        let up = [event(.leftMouseUp, end)].compactMap(\.self)
        for queued in moves.compactMap({ event(.leftMouseDragged, $0) }) + (holding == .zero ? up : []) {
            NSApp.postEvent(queued, atStart: false)
        }
        if let down = event(.leftMouseDown, start) { window.sendEvent(down) }
        try? await Task.sleep(for: .milliseconds(600) + holding)
        guard holding != .zero else { return }

        up.forEach { NSApp.postEvent($0, atStart: false) }
        try? await Task.sleep(for: .milliseconds(300))
    }

    private static func copied() -> String {
        let target = NSApp.target(forAction: #selector(NSText.copy(_:)), to: nil, from: nil)
        print("select: copy goes to \(target.map { String(describing: type(of: $0)) } ?? "nothing")")
        guard let view = target as? NSTextView else { return "" }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        _ = view.writeSelection(to: pasteboard, types: [.string])
        let text = pasteboard.string(forType: .string) ?? ""
        print("select: copied \(text.debugDescription)")
        return text
    }

    private static func check(_ name: String, _ text: String, inOrder expected: [String], excluding unexpected: [String] = []) -> Bool {
        var cursor = text.startIndex
        for phrase in expected {
            guard let range = text.range(of: phrase, range: cursor..<text.endIndex) else { return fail(name, "missing \(phrase.debugDescription) in order") }

            cursor = range.upperBound
        }
        if let phrase = unexpected.first(where: text.contains) { return fail(name, "unexpected \(phrase.debugDescription)") }

        print("select: \(name) PASS")
        return true
    }

    private static func fail(_ name: String, _ reason: String) -> Bool {
        print("select: \(name) FAIL \(reason)")
        return false
    }
}
#endif
