#if DEBUG
import AppKit
import BerthCore
import CoreFoundation

extension Snapshot {
    static func captureToolbarProbe(store: Store, window: NSWindow) async -> Never {
        let passed = await probeToolbar(store: store, window: window)
        print("toolbar probe summary \(passed ? "PASS" : "FAIL")")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }

    static func captureToolbarSweep(store: Store, window: NSWindow, prefix: String) async -> Never {
        let defaults = UserDefaults.standard
        let widths = (defaults.string(forKey: "snapshotToolbarWidths") ?? "").split(separator: ",").compactMap { Double($0) }.filter { $0.isFinite && $0 > 0 }
        if widths.isEmpty { fail("-snapshotToolbarWidths needs a comma separated list of widths") }

        prepareToolbarSession(store: store)
        if defaults.string(forKey: "snapshotToolbarSweepPane") == "changes" { store.showReviewPane(.changes) }
        try? await Task.sleep(for: .seconds(2))
        let settle = defaults.object(forKey: "snapshotToolbarSettleMs") as? Int ?? 800
        let height = window.contentRect(forFrameRect: window.frame).height
        for width in widths {
            window.setContentSize(NSSize(width: width, height: height))
            try? await Task.sleep(for: .milliseconds(settle))
            if settle >= 500 { captureToolbar(of: window, to: "\(prefix)-\(Int(width)).png") }
            let frames = (window.toolbar?.items ?? []).compactMap { item -> String? in
                guard let view = item.view, view.window === window, !view.isHiddenOrHasHiddenAncestor else { return nil }

                let frame = view.convert(view.bounds, to: nil)
                return "\(item.itemIdentifier.rawValue)=[\(Int(frame.minX)),\(Int(frame.maxX))]"
            }
            print("toolbar sweep \(Int(width)) \(frames.joined(separator: " ")) \(ToolbarProbeLayout(window: window, isTrailing: false).description)")
        }
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }

    private static func prepareToolbarSession(store: Store) {
        if store.selectedSessionID == nil {
            let folder = FileManager.default.temporaryDirectory.path
            let parent = UUID()
            store.openShell(cwd: folder, id: parent)
            store.tabs.replaceAll(store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: folder, sessionID: "snapshot-toolbar", terminal: $0.terminal) : $0 })
            store.activate(.tab(parent))
            store.showBrowserPane()
        }
    }

    private static func probeToolbar(store: Store, window: NSWindow) async -> Bool {
        let defaults = UserDefaults.standard
        let isTrailing = defaults.string(forKey: "sidebarPosition") == SidebarPosition.right.rawValue
        prepareToolbarSession(store: store)

        let deadline = ContinuousClock.now + .seconds(5)
        while toolbarSwitcher(in: window) == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard toolbarSwitcher(in: window) != nil else {
            let identifiers = window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []
            print("toolbar probe FAIL no real toolbar: toolbar nil=\(window.toolbar == nil), item identifiers=\(identifiers)")
            return false
        }
        guard defaults.bool(forKey: GeneralSettings.reviewKey) else {
            print("toolbar probe FAIL requires -reviewEnabled YES")
            return false
        }

        if defaults.bool(forKey: "snapshotToolbarConversation") { AppAction.showConversation.perform(on: store) }
        try? await Task.sleep(for: .milliseconds(800))

        let modes = SessionPane.allCases.filter { mode in
            switch mode {
            case .simulator: store.isSimulatorAvailable
            default: true
            }
        }
        var passed = true
        for from in modes {
            for to in modes where from != to {
                let label = "toolbar probe \(from.title)->\(to.title)"
                if store.shownPane != from, !selectToolbarPane(from, in: window, label: label) {
                    passed = false
                    continue
                }
                try? await Task.sleep(for: .milliseconds(600))
                let switchPassed = await probeToolbarSwitch(from: from, to: to, store: store, window: window, isTrailing: isTrailing)
                passed = passed && switchPassed
            }
        }
        return passed
    }

    private static func probeToolbarSwitch(from: SessionPane, to: SessionPane, store: Store, window: NSWindow, isTrailing: Bool) async -> Bool {
        let label = "toolbar probe \(from.title)->\(to.title)"
        let baseline = ToolbarProbeSample(window: window)
        guard store.shownPane == from else {
            print("\(label) FAIL source pane did not open")
            return false
        }

        let expectsPanel = to != .browser
        let expectsStableFrame = !isTrailing || (from != .browser && expectsPanel)
        var result = ToolbarProbeResult()
        var switchedAt = ContinuousClock.now

        @MainActor
        func record() {
            let elapsed = switchedAt.duration(to: .now).components
            let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            let sample = ToolbarProbeSample(window: window)
            let issues = result.record(sample, against: baseline, expectsGap: !isTrailing, expectsStableFrame: expectsStableFrame)
            if !issues.isEmpty, result.reported < 3 {
                result.reported += 1
                print("\(label) tick=\(result.ticks) ms=\(String(format: "%.2f", milliseconds)) \(issues.joined(separator: ", "))")
            }
        }

        let loop = CFRunLoopGetMain()
        let turnActivities: CFRunLoopActivity = [.beforeWaiting, .afterWaiting]
        let commitActivities: CFRunLoopActivity = [.beforeWaiting, .exit]
        let turnObserver = CFRunLoopObserverCreateWithHandler(nil, turnActivities.rawValue, true, .min) { _, _ in
            MainActor.assumeIsolated { record() }
        }
        // Core Animation flushes implicit transactions before the run loop sleeps or exits.
        let commitObserver = CFRunLoopObserverCreateWithHandler(nil, commitActivities.rawValue, true, .max) { _, _ in
            MainActor.assumeIsolated { record() }
        }
        CFRunLoopAddObserver(loop, turnObserver, .commonModes)
        CFRunLoopAddObserver(loop, commitObserver, .commonModes)
        defer {
            CFRunLoopRemoveObserver(loop, turnObserver, .commonModes)
            CFRunLoopRemoveObserver(loop, commitObserver, .commonModes)
        }

        switchedAt = .now
        guard selectToolbarPane(to, in: window, label: label) else { return false }

        record()
        try? await Task.sleep(until: switchedAt + .seconds(1), clock: .continuous)
        record()

        let toReached = store.shownPane == to
        if !toReached { print("\(label) target pane did not open") }
        let layout = ToolbarProbeLayout(window: window, isTrailing: isTrailing)
        let layoutFailure = layout.failure(expectsPanel: expectsPanel)
        if let layoutFailure { print("\(label) \(layoutFailure)") }
        let passed = !result.sawFailure && toReached && layoutFailure == nil
        print("\(label) ticks=\(result.ticks) gone=\(result.gone) hidden=\(result.hidden) zeroSize=\(result.zeroSize) alpha0=\(result.alpha0) itemRecreated=\(result.itemRecreated) gapItemRecreated=\(result.gapItemRecreated) viewRecreated=\(result.viewRecreated) controlRecreated=\(result.controlRecreated) frameChanges=\(result.frameChanges) maxFrameDelta=\(String(format: "%.3f", result.maxFrameDelta)) \(layout.description) \(passed ? "PASS" : "FAIL")")
        return passed
    }
}

private func toolbarSwitcher(in window: NSWindow) -> NSToolbarItem? {
    window.toolbar?.items.first { $0.itemIdentifier.rawValue.contains("session-mode-switcher") }
}

private func toolbarGap(in window: NSWindow) -> NSToolbarItem? {
    window.toolbar?.items.first { $0.itemIdentifier.rawValue.contains("session-mode-gap") }
}

func segmentedControl(in view: NSView) -> NSSegmentedControl? {
    if let control = view as? NSSegmentedControl { return control }
    return view.subviews.lazy.compactMap(segmentedControl).first
}

private func selectToolbarPane(_ mode: SessionPane, in window: NSWindow, label: String) -> Bool {
    guard let control = toolbarSwitcher(in: window)?.view.flatMap(segmentedControl),
          let index = (0..<control.segmentCount).first(where: { control.toolTip(forSegment: $0)?.hasPrefix("\(mode.title) (") == true })
    else {
        print("\(label) FAIL missing \(mode.title) segment")
        return false
    }

    control.selectedSegment = index
    guard control.sendAction(control.action, to: control.target) else {
        print("\(label) FAIL could not send \(mode.title) segment action")
        return false
    }

    return true
}

private struct ToolbarProbeLayout {
    let windowWidth: CGFloat
    let isTrailing: Bool
    let switcher: CGRect?
    let panel: CGRect?
    let buttonsMaxX: CGFloat?
    let title: CGRect?

    init(window: NSWindow, isTrailing: Bool) {
        windowWidth = window.frame.width
        let titleFrame = Self.titleFrame(in: window)
        title = titleFrame
        self.isTrailing = isTrailing
        let switcherItem = toolbarSwitcher(in: window)
        let gapItem = toolbarGap(in: window)
        switcher = Self.frame(of: switcherItem?.view, in: window)
        panel = Self.frame(of: Self.panelView(in: window, isTrailing: isTrailing), in: window)
        if let switcher {
            buttonsMaxX = window.toolbar?.items.compactMap { item -> CGFloat? in
                guard item !== switcherItem, item !== gapItem, let frame = Self.frame(of: item.view, in: window), frame.minX < switcher.minX, let titleFrame, frame.minX > titleFrame.minX else { return nil }

                return frame.maxX
            }.max()
        } else {
            buttonsMaxX = nil
        }
    }

    var description: String {
        func span(_ frame: CGRect) -> String { String(format: "[%.2f,%.2f]", frame.minX, frame.maxX) }
        let buttons = buttonsMaxX.map { String(format: "%.2f", $0) } ?? "none"
        return "title=\(title.map(span) ?? "missing") switcher=\(switcher.map(span) ?? "missing") panel=\(panel.map(span) ?? "closed") buttonsMaxX=\(buttons)"
    }

    func failure(expectsPanel: Bool) -> String? {
        guard (panel != nil) == expectsPanel else { return expectsPanel ? "panel did not open" : "panel did not close" }
        guard title != nil else { return "title is missing from the toolbar" }
        guard let switcher else { return "switcher frame missing" }

        if isTrailing {
            if let panel, !(panel.maxX...(panel.maxX + 80)).contains(switcher.minX) { return "switcher is outside the leading edge of the detail column" }
        } else if let panel {
            if !(panel.minX...panel.maxX).contains(switcher.maxX) { return "switcher is outside the panel" }
            if let buttonsMaxX, !((panel.minX - 12)...panel.minX).contains(buttonsMaxX) { return "toolbar buttons are outside the middle column's trailing edge" }
        } else {
            if switcher.maxX < windowWidth - 24 { return "switcher is away from the window's trailing edge" }
            if let buttonsMaxX, buttonsMaxX > switcher.minX { return "toolbar buttons overlap the switcher" }
        }
        return nil
    }

    private static func titleFrame(in window: NSWindow) -> CGRect? {
        func find(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.stringValue == window.title { return field }
            return view.subviews.lazy.compactMap(find).first
        }

        return window.contentView?.superview.flatMap(find).flatMap { frame(of: $0, in: window) }
    }

    private static func frame(of view: NSView?, in window: NSWindow) -> CGRect? {
        guard let view, view.window === window, !view.isHiddenOrHasHiddenAncestor, view.frame.width > 0 else { return nil }

        return view.convert(view.bounds, to: nil)
    }

    private static func panelView(in window: NSWindow, isTrailing: Bool) -> NSView? {
        guard let root = window.contentView?.superview else { return nil }

        func findSplit(in view: NSView, matching: (NSSplitView) -> Bool) -> NSSplitView? {
            if let split = view as? NSSplitView, split.isVertical, split.arrangedSubviews.count > 1, matching(split) { return split }
            for subview in view.subviews {
                if let split = findSplit(in: subview, matching: matching) { return split }
            }
            return nil
        }

        let inspectorSplit = findSplit(in: root) { split in
            abs((split.arrangedSubviews.first?.frame.width ?? 0) - window.frame.width) <= 0.5
        }
        guard isTrailing else { return inspectorSplit?.arrangedSubviews.last }

        let navigationRoot = inspectorSplit?.arrangedSubviews.first ?? root
        let navigationSplit = findSplit(in: navigationRoot) { split in
            split.identifier?.rawValue != "terminalSplit" && (split.bounds.width < window.frame.width - 0.5 ||
                (split.arrangedSubviews.first?.frame.width ?? 0) < split.bounds.width - 0.5)
        }
        return navigationSplit?.arrangedSubviews.first
    }
}

private struct ToolbarProbeSample {
    let item: ObjectIdentifier?
    let gapItem: ObjectIdentifier?
    let view: ObjectIdentifier?
    let control: ObjectIdentifier?
    let isAttached: Bool
    let isHidden: Bool
    let size: CGSize?
    let windowFrame: CGRect?
    let alpha: CGFloat?

    init(window: NSWindow) {
        let item = toolbarSwitcher(in: window)
        let view = item?.view
        self.item = item.map(ObjectIdentifier.init)
        gapItem = toolbarGap(in: window).map(ObjectIdentifier.init)
        self.view = view.map(ObjectIdentifier.init)
        control = view.flatMap(segmentedControl).map(ObjectIdentifier.init)
        isAttached = view?.window === window
        isHidden = view?.isHiddenOrHasHiddenAncestor == true
        size = view?.frame.size
        windowFrame = isAttached ? view.map { $0.convert($0.bounds, to: nil) } : nil
        alpha = view?.alphaValue
    }
}

private struct ToolbarProbeResult {
    var ticks = 0
    var gone = 0
    var hidden = 0
    var zeroSize = 0
    var alpha0 = 0
    var itemRecreated = false
    var gapItemRecreated = false
    var viewRecreated = false
    var controlRecreated = false
    var frameChanges = 0
    var maxFrameDelta: CGFloat = 0
    var sawFailure = false
    var reported = 0

    mutating func record(_ sample: ToolbarProbeSample, against baseline: ToolbarProbeSample, expectsGap: Bool, expectsStableFrame: Bool) -> [String] {
        ticks += 1
        var issues: [String] = []
        if !sample.isAttached {
            gone += 1
            issues.append(sample.item == nil ? "item missing" : sample.view == nil ? "view missing" : "view detached")
        }
        if sample.isHidden {
            hidden += 1
            issues.append("hidden")
        }
        if let size = sample.size, size.width <= 0 || size.height <= 0 {
            zeroSize += 1
            issues.append("zero size")
        }
        if sample.alpha == 0 {
            alpha0 += 1
            issues.append("alpha 0")
        }
        if sample.control == nil { issues.append("control missing") }
        if let item = sample.item, item != baseline.item {
            itemRecreated = true
            issues.append("item recreated")
        }
        if expectsGap {
            if sample.gapItem == nil { issues.append("gap item missing") }
            if let gapItem = sample.gapItem, gapItem != baseline.gapItem {
                gapItemRecreated = true
                issues.append("gap item recreated")
            }
        }
        if let view = sample.view, view != baseline.view {
            viewRecreated = true
            issues.append("view recreated")
        }
        if let control = sample.control, control != baseline.control {
            controlRecreated = true
            issues.append("control recreated")
        }
        if let frame = sample.windowFrame, let start = baseline.windowFrame {
            let delta = max(abs(frame.minX - start.minX), abs(frame.maxX - start.maxX))
            if delta > 0 { frameChanges += 1 }
            maxFrameDelta = max(maxFrameDelta, delta)
            if expectsStableFrame, delta > 0.5 { issues.append("frame delta \(String(format: "%.3f", delta)) pt") }
        }
        sawFailure = sawFailure || !issues.isEmpty
        return issues
    }
}
#endif
