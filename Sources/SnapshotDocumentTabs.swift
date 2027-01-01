#if DEBUG
import AppKit
import BerthCore
import BerthUI

extension Snapshot {
    static var tabFrames: [String: CGRect] = [:]

    static func recordTabFrame(_ frame: CGRect, for title: String) {
        tabFrames[title] = frame
    }

    static let persistsDocumentTabs: Bool = {
        guard UserDefaults.standard.bool(forKey: "snapshotDocumentTabsPersist") else { return false }
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, Bundle.main.bundleIdentifier != "dev.gustaf.berth" else {
            FileHandle.standardError.write(Data("snapshot: -snapshotDocumentTabsPersist needs CFFIXED_USER_HOME and a copy of Berth.app with another bundle identifier, because CFFIXED_USER_HOME does not move UserDefaults\n".utf8))
            exit(1)
        }

        return true
    }()

    static func tabSummary(of model: ReviewModel) -> String {
        let names = model.tabs.map { tab -> String in
            let document = tab.document
            if let agent = document.agent { return "agent \(agent)" }
            if let subagent = document.subagent { return "subagent \(subagent.id)" }
            if let issue = document.issue { return "issue #\(issue.number)" }
            if document.pullRequestTab == .details { return "PR #\(document.pullRequestNumber ?? 0)" }

            return "\(document.path) \(String(describing: document.compare))"
        }
        return "\(names.joined(separator: " | ")), selected \(model.tabs.firstIndex { $0.id == model.selectedTabID }.map(String.init) ?? "none")"
    }

    static func probeDocumentTabsRestored(model: ReviewModel, save: (String) -> Void) async {
        try? await Task.sleep(for: .seconds(2))
        print("document tabs restored \(tabSummary(of: model))")
        save(".restored.png")
    }

    static func openDocumentTabs(_ paths: [String], store: Store, model: ReviewModel, save: (String) -> Void) async {
        let leavesPreview = UserDefaults.standard.bool(forKey: "snapshotDocumentTabsPreview")
        let agent = UserDefaults.standard.string(forKey: "snapshotDocumentTabsAgent").flatMap { agent in
            store.reveal(.agent(agent))
            for tab in model.tabs { model.keep(tab.id) }
            return model.selectedTabID
        }
        for (index, path) in paths.enumerated() {
            model.open(model.workingDocument(path))
            guard !leavesPreview || index < paths.count - 1 else { continue }

            for tab in model.tabs { model.keep(tab.id) }
        }
        if let agent { model.showTab(agent) }
        try? await Task.sleep(for: .seconds(1.5))
        print("document tabs open \(model.tabs.count)")
        save(".open.png")
    }

    static func sendMouse(_ type: NSEvent.EventType, at point: CGPoint, clickCount: Int = 1, in window: NSWindow) {
        guard let height = window.contentView?.bounds.height else { return }

        let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x, y: height - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1)
        event.map(window.sendEvent)
    }

    static func dragDocumentTab(_ title: String, by distance: CGFloat, steps: Int, in window: NSWindow, frame: (Int) async -> Void = { _ in }) async -> Bool {
        guard let start = tabFrames[title] else { return false }

        let point = CGPoint(x: start.midX, y: start.midY)
        sendMouse(.leftMouseDown, at: point, in: window)
        try? await Task.sleep(for: .milliseconds(60))
        for step in 1...steps {
            sendMouse(.leftMouseDragged, at: CGPoint(x: point.x + distance * CGFloat(step) / CGFloat(steps), y: point.y), in: window)
            try? await Task.sleep(for: .milliseconds(40))
            await frame(step)
        }
        sendMouse(.leftMouseUp, at: CGPoint(x: point.x + distance, y: point.y), in: window)
        return true
    }

    static func probeTabStrip(store: Store, model: ReviewModel, window: NSWindow, save: (String) -> Void) async {
        let title = { (tab: ReviewTab) in (tab.document.path as NSString).lastPathComponent }
        let order = { model.tabs.map(title).joined(separator: ", ") }
        let report = { (name: String, passes: Bool, detail: String) in print("tab strip \(name) \(passes ? "PASS" : "FAIL"): \(detail)") }
        func capture(_ name: String, _ times: [Int]) async {
            let start = ContinuousClock.now
            for (index, time) in times.enumerated() {
                try? await Task.sleep(until: start + .milliseconds(time), clock: .continuous)
                save(".\(name)-\(index).png")
                print("tab strip \(name) frame \(index) at \(Int(milliseconds(ContinuousClock.now - start))) ms")
            }
        }

        let keyWindow: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        let isKey: @convention(block) (NSWindow) -> Bool = { $0 === window }
        method_setImplementation(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow))!, imp_implementationWithBlock(keyWindow))
        method_setImplementation(class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow))!, imp_implementationWithBlock(isKey))
        window.becomeKey()

        if let expected = UserDefaults.standard.string(forKey: "snapshotTabStripFit") {
            try? await Task.sleep(for: .milliseconds(500))
            guard let strip = tabFrames["document tab strip"] else { return report("fit", false, "no strip frame") }

            let frames = model.tabs.map { tabFrames[title($0)] ?? .zero }
            let inside = { (frame: CGRect) in frame.minX >= strip.minX - 1 && frame.maxX <= strip.maxX + 1 }
            let detail = "\(model.tabs.count) tabs, strip \(Int(strip.minX))-\(Int(strip.maxX)), tabs \(zip(model.tabs, frames).map { "\(title($0.0)) \(Int($0.1.minX))-\(Int($0.1.maxX))" })"
            if expected == "fits" {
                let atStart = frames.first.map { abs($0.minX - strip.minX - PillStyle.compactInset) < 1.5 } ?? false
                report("fit shows every tab at offset 0", frames.allSatisfy(inside) && atStart, detail)
            } else {
                let selected = model.selectedTab.flatMap { tabFrames[title($0)] }
                report("overflow scrolls with the selected tab visible", !frames.allSatisfy(inside) && selected.map(inside) == true, detail)
            }
            save(".fit.png")
            return
        }

        if UserDefaults.standard.bool(forKey: "snapshotTabStripDragUnselected"), model.tabs.count > 2 {
            model.showTab(model.tabs[model.tabs.count - 1].id)
            try? await Task.sleep(for: .milliseconds(1200))
            let dragged = title(model.tabs[model.tabs.count - 2])
            let neighbour = title(model.tabs[model.tabs.count - 3])
            guard let start = tabFrames[dragged], let width = tabFrames[neighbour]?.width else { return report("drag unselected", false, "no frames") }

            let distance = -width * 1.2
            var drift = 0.0
            _ = await dragDocumentTab(dragged, by: distance, steps: 12, in: window) { _ in
                guard let frame = tabFrames[dragged] else { return }

                drift = max(drift, abs(frame.midX - start.midX))
            }
            try? await Task.sleep(for: .milliseconds(1000))
            let landed = model.tabs.firstIndex { title($0) == dragged } == model.tabs.count - 3
            report("drag unselected keeps the pointer offset", drift < 6 && landed, "largest drift \(Int(drift)) pt, \(order())")
            save(".unselected.png")
            return
        }

        if let hovered = forcedHover.first, let tab = model.tabs.first(where: { title($0) == hovered }), let frame = tabFrames[hovered],
           let event = CGEvent(mouseEventSource: nil, mouseType: .otherMouseUp, mouseCursorPosition: CGPoint(x: frame.midX, y: frame.midY), mouseButton: .center).flatMap(NSEvent.init(cgEvent:)) {
            NSApp.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(500))
            report("middle click closes", !model.tabs.contains { $0.id == tab.id }, order())
            return
        }

        save(".strip.png")
        for name in model.tabs.map(title).reversed() {
            guard let frame = tabFrames[name] else { continue }

            sendMouse(.leftMouseDown, at: CGPoint(x: frame.midX, y: frame.midY), in: window)
            try? await Task.sleep(for: .milliseconds(30))
            sendMouse(.leftMouseUp, at: CGPoint(x: frame.midX, y: frame.midY), in: window)
            try? await Task.sleep(for: .milliseconds(500))
            report("click selects \(name)", model.selectedTab.map(title) == name, "frame \(Int(frame.minX))-\(Int(frame.maxX))")
        }
        let insert = UserDefaults.standard.string(forKey: "snapshotTabStripInsert") ?? "ledger-03.txt"
        model.open(model.workingDocument(insert))
        await capture("insert", [0, 50, 100, 150, 220, 600])
        report("insert opens a preview tab", model.selectedTab.map { title($0) == (insert as NSString).lastPathComponent && $0.isPreview } == true, order())

        guard model.tabs.count >= 3, let first = model.tabs.first else { return report("drag reorder", false, "needs three tabs, has \(order())") }

        model.showTab(first.id)
        try? await Task.sleep(for: .milliseconds(800))
        print("tab strip frames \(model.tabs.map { "\(title($0)) \(tabFrames[title($0)].map { "\(Int($0.minX))-\(Int($0.maxX))" } ?? "none")" })")
        let distance = (tabFrames[title(model.tabs[1])]?.width ?? 0) + (tabFrames[title(model.tabs[2])]?.width ?? 0)
        let before = order()
        let dragged = await dragDocumentTab(title(first), by: distance, steps: 12, in: window) { step in
            if step.isMultiple(of: 3) { save(".drag-\(step / 3 - 1).png") }
        }
        await capture("drop", [0, 80, 160, 500])
        report("drag reorder", dragged && model.tabs.firstIndex { $0.id == first.id } == 2, "\(before) → \(order())")
        print("tab strip frames \(model.tabs.map { "\(title($0)) \(tabFrames[title($0)].map { "\(Int($0.minX))-\(Int($0.maxX))" } ?? "none")" })")
        if let frame = tabFrames[(insert as NSString).lastPathComponent], let preview = model.tabs.first(where: { title($0) == (insert as NSString).lastPathComponent }) {
            let point = CGPoint(x: frame.midX, y: frame.midY)
            for clickCount in [1, 2] {
                sendMouse(.leftMouseDown, at: point, clickCount: clickCount, in: window)
                try? await Task.sleep(for: .milliseconds(30))
                sendMouse(.leftMouseUp, at: point, clickCount: clickCount, in: window)
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(400))
            report("double-click keeps", model.tabs.first { $0.id == preview.id }?.isPreview == false, order())
        }

        if let frame = tabFrames[title(model.tabs[0])] {
            sendMouse(.leftMouseDown, at: CGPoint(x: frame.midX, y: frame.midY), in: window)
            try? await Task.sleep(for: .milliseconds(30))
            sendMouse(.leftMouseUp, at: CGPoint(x: frame.midX, y: frame.midY), in: window)
            try? await Task.sleep(for: .milliseconds(400))
            report("click after double-click selects", model.selectedTabID == model.tabs[0].id, order())
        }

        guard let selected = model.selectedTab, let frame = tabFrames[title(selected)], let index = model.tabs.firstIndex(where: { $0.id == selected.id }) else { return }

        let neighbour = model.tabs.indices.contains(index + 1) ? model.tabs[index + 1].id : index > 0 ? model.tabs[index - 1].id : nil
        let closePoint = CGPoint(x: frame.minX + 11, y: frame.midY)
        sendMouse(.leftMouseDown, at: closePoint, in: window)
        sendMouse(.leftMouseUp, at: closePoint, in: window)
        try? await Task.sleep(for: .milliseconds(600))
        report("close button closes the selected tab", !model.tabs.contains { $0.id == selected.id } && model.selectedTabID == neighbour, order())
        save(".closed.png")

        if UserDefaults.standard.bool(forKey: "snapshotPerf") { await measurePerformance(window: window, store: store, requestedSteps: ["strip"]) }
    }

    static func probeDocumentTabs(store: Store, model: ReviewModel, window: NSWindow, save: (String) -> Void) async {
        let settle = { try? await Task.sleep(for: .seconds(1)) }
        let keepAll = { for tab in model.tabs { model.keep(tab.id) } }
        store.reveal(.pullRequest(PullRequestLink(repository: "acme/billing", number: 1445)))
        keepAll()
        store.reveal(.issue(IssueRef(repository: "acme/billing", number: 377)))
        keepAll()
        if let sha = model.status?.commits.first?.sha {
            store.reveal(.commit(sha, model: model))
            await settle()
            keepAll()
        }
        for child in ["b4", "c2"] { store.reveal(.agent(child)) }
        model.open(model.workingDocument("README.md"))
        keepAll()
        await settle()
        print("document tabs \(model.tabs.count): \(model.tabs.map { $0.document.path.isEmpty ? ($0.document.issue != nil ? "issue" : "pr") : $0.document.path }.joined(separator: ", "))")
        save(".tabs.png")
        guard let agent = model.tabs.first(where: { $0.document.agent == "b4" }) else { return print("document tabs FAIL no agent tab") }

        if UserDefaults.standard.bool(forKey: "snapshotPerf") { await measurePerformance(window: window, store: store, requestedSteps: ["tabs"]) }
        model.showTab(agent.id)
        try? await Task.sleep(for: .seconds(4))
        print("document tabs select agent \(model.selectedTabID == agent.id ? "PASS" : "FAIL"), side conversation \(store.sideConversationModels.count)")
        save(".agent.png")
        let first = model.tabs[0].id
        model.moveTab(first, to: model.tabs.count - 1)
        print("document tabs move \(model.tabs.last?.id == first ? "PASS" : "FAIL")")
        let before = model.selectedTabID
        model.cycleTab(by: 1)
        model.cycleTab(by: -1)
        print("document tabs cycle \(model.selectedTabID == before ? "PASS" : "FAIL")")
        store.closeDiff(tab: agent.id)
        print("document tabs close agent \(model.tabs.contains { $0.id == agent.id } ? "FAIL" : "PASS"), side conversation \(store.sideConversationModels.count)")
        model.showTab(model.tabs[1].id)
        print("document tabs final \(tabSummary(of: model))")
        UserDefaults.standard.synchronize()
    }
}
#endif
