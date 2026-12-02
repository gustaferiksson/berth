#if DEBUG
import AppKit
import SwiftUI

extension Snapshot {
    nonisolated(unsafe) static var tabFrames: [String: CGRect] = [:]

    nonisolated(unsafe) static var faviconFrames: [String: CGRect] = [:]

    static func recordTabFrame(_ frame: CGRect, for title: String) {
        tabFrames[title] = frame
    }

    static func recordFaviconFrame(_ frame: CGRect, for title: String) {
        faviconFrames[title] = frame
    }

    static func probeTabTitleShift(store: Store) async {
        guard let key = store.browser.sessionKey else { return }

        let tabs = store.browser.tabs(in: key)
        for tab in tabs {
            guard let other = tabs.first(where: { $0 !== tab }) else { continue }

            store.browser.select(other, in: key)
            try? await Task.sleep(for: .milliseconds(700))
            let unselected = (favicon: (faviconFrames[tab.displayTitle]?.minX ?? 0) - (tabFrames[tab.displayTitle]?.midX ?? 0), tab: tabFrames[tab.displayTitle]?.width ?? -1)
            store.browser.select(tab, in: key)
            try? await Task.sleep(for: .milliseconds(700))
            let selected = (favicon: (faviconFrames[tab.displayTitle]?.minX ?? 0) - (tabFrames[tab.displayTitle]?.midX ?? 0), tab: tabFrames[tab.displayTitle]?.width ?? -1)
            let passes = abs(unselected.favicon - selected.favicon) < 0.5
            print("browser tab title shift \(tab.displayTitle) \(passes ? "PASS" : "FAIL"): favicon offset from tab centre \(unselected.favicon) unselected, \(selected.favicon) selected, tab width \(unselected.tab) and \(selected.tab)")
        }
    }

    static func forcedDropEdge(for title: String) -> HorizontalEdge? {
        let parts = (UserDefaults.standard.string(forKey: "snapshotBrowserDropEdge") ?? "").split(separator: "|")
        guard parts.count == 2, parts[0] == title else { return nil }

        return parts[1] == "leading" ? .leading : .trailing
    }

    private static func write(_ window: NSWindow, to url: URL) {
        guard let image = image(of: window) else { return }

        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, in window: NSWindow) {
        guard let height = window.contentView?.bounds.height else { return }

        let location = NSPoint(x: x, y: height - y)
        let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        event.map(window.sendEvent)
    }

    private static func dragTab(_ title: String, from startX: CGFloat? = nil, by dx: CGFloat, in window: NSWindow, shot: URL? = nil) async -> [String: CGRect] {
        guard let frame = tabFrames[title] else { return [:] }

        let x = startX ?? frame.midX
        let steps = 12
        var mid: [String: CGRect] = [:]
        mouse(.leftMouseDown, x: x, y: frame.midY, in: window)
        try? await Task.sleep(for: .milliseconds(60))
        for step in 1...steps {
            mouse(.leftMouseDragged, x: x + dx * CGFloat(step) / CGFloat(steps), y: frame.midY, in: window)
            try? await Task.sleep(for: .milliseconds(50))
            guard step == 8 else { continue }

            try? await Task.sleep(for: .milliseconds(350))
            mid = tabFrames
            if let shot { write(window, to: shot) }
        }
        mouse(.leftMouseUp, x: x + dx, y: frame.midY, in: window)
        try? await Task.sleep(for: .milliseconds(800))
        return mid
    }

    static func probeTabDrag(store: Store, window: NSWindow, directory: URL) async {
        guard let key = store.browser.sessionKey else { return }

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = { store.browser.tabs(in: key).map(\.displayTitle) }
        let pinned = { store.browser.pinned.map(\.displayTitle) }
        let selected = { store.browser.shownTab?.displayTitle ?? "none" }
        let png = { (name: String) in directory.appending(path: "\(name).png") }
        let report = { (name: String, passes: Bool, detail: String) in print("browser tab drag \(name) \(passes ? "PASS" : "FAIL"): \(detail)") }
        let initialSession = session()
        let initialPinned = pinned()
        guard initialPinned.count == 2, initialSession.count == 4 else {
            print("browser tab drag FAIL: needs the default fixture, got pinned \(initialPinned), session \(initialSession)")
            return
        }

        try? await Task.sleep(for: .milliseconds(500))
        write(window, to: png("0-before"))
        let initialSelected = selected()
        let others = initialSession.filter { $0 != initialSelected }
        guard let moved = others.last, let target = others.first, let movedFrame = tabFrames[moved], let targetFrame = tabFrames[target] else {
            print("browser tab drag FAIL: no unselected session tabs")
            return
        }

        let movedWidth = movedFrame.width
        let dx = targetFrame.midX - movedFrame.midX - 3
        let expected = initialSession.filter { $0 != moved }.enumerated().reduce(into: [String]()) { order, item in
            if item.element == target { order.append(moved) }
            order.append(item.element)
        }
        let mid = await dragTab(moved, by: dx, in: window, shot: png("1-mid-drag"))
        let dragged = mid[moved]
        let slid = initialSession.filter { $0 != moved && (mid[$0]?.minX ?? 0) != tabFrames[$0]?.minX }
        report("mid-drag follows pointer", abs((dragged?.midX ?? -1000) - (movedFrame.midX + dx)) < 2, "tab centre \(dragged?.midX ?? -1) vs pointer \(movedFrame.midX + dx)")
        let neighbour = mid[target]
        report("mid-drag neighbours slide", abs((neighbour?.minX ?? 0) - (targetFrame.minX + movedWidth)) < 2, "\(target) at \(neighbour?.minX ?? -1), expected \(targetFrame.minX + movedWidth), slid after release \(slid)")
        write(window, to: png("2-released"))
        report("reorder commits", session() == expected && selected() == initialSelected, "order \(session()), selection \(selected()) (was \(initialSelected)), drag never selects")

        let wiggled = session()
        guard let wiggleTab = wiggled.first(where: { $0 != selected() }) else { return }

        _ = await dragTab(wiggleTab, by: 2, in: window)
        report("click with 2 pt wiggle selects", session() == wiggled && selected() == wiggleTab, "order \(session()), selected \(selected())")

        guard let first = session().first, let firstFrame = tabFrames[first] else { return }

        let clampedMid = await dragTab(first, by: -400, in: window, shot: png("3-clamped"))
        report("clamped to the strip", (clampedMid[first]?.minX ?? -1000) >= firstFrame.minX - 0.5, "minX \(clampedMid[first]?.minX ?? -1), strip starts at \(firstFrame.minX)")

        guard let pinnedFirst = pinned().first, let pinnedSecond = pinned().last, let pinnedFrame = tabFrames[pinnedFirst], let secondFrame = tabFrames[pinnedSecond] else { return }

        _ = await dragTab(pinnedFirst, by: secondFrame.midX - pinnedFrame.midX + 3, in: window, shot: png("4-pinned"))
        report("pinned reorder", pinned() == [pinnedSecond, pinnedFirst], "pinned \(pinned())")

        let current = selected()
        if let selectedFrame = tabFrames[current], let before = Optional(session()) {
            _ = await dragTab(current, from: selectedFrame.minX + 15, by: 120, in: window)
            report("close button never drags", session() == before && pinned().count == 2, "order \(session())")
        }
    }
}
#else
import SwiftUI

extension Snapshot {
    static func recordTabFrame(_: CGRect, for _: String) {}
    static func recordFaviconFrame(_: CGRect, for _: String) {}
    static func forcedDropEdge(for _: String) -> HorizontalEdge? { nil }
}
#endif
