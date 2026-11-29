#if DEBUG
import AppKit
import CoreFoundation

extension Snapshot {
    static func captureToolbarProbe(store: Store, window: NSWindow, backgroundTasksFolder: URL?) async -> Never {
        let passed = await probeToolbar(store: store, window: window)
        print("toolbar probe summary \(passed ? "PASS" : "FAIL")")
        if let backgroundTasksFolder { try? FileManager.default.removeItem(at: backgroundTasksFolder) }
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }

    private static func probeToolbar(store: Store, window: NSWindow) async -> Bool {
        let defaults = UserDefaults.standard
        if store.selectedSessionID == nil {
            let folder = FileManager.default.temporaryDirectory.path
            let parent = UUID()
            store.openShell(cwd: folder, id: parent)
            store.tabs = store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: folder, sessionID: "snapshot-toolbar", terminal: $0.terminal) : $0 }
            store.activate(.tab(parent))
            store.showBrowserPane()
        }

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

        let modes = SessionPane.allCases.filter { mode in
            switch mode {
            case .tasks: store.canShowTasksPane
            case .simulator: store.isSimulatorAvailable
            default: true
            }
        }
        var passed = true
        for from in modes {
            for to in modes where from != to {
                if store.shownPane != from { store.selectPane(from) }
                try? await Task.sleep(for: .milliseconds(600))
                let switchPassed = await probeToolbarSwitch(from: from, to: to, store: store, window: window)
                passed = passed && switchPassed
            }
        }
        return passed
    }

    private static func probeToolbarSwitch(from: SessionPane, to: SessionPane, store: Store, window: NSWindow) async -> Bool {
        let label = "toolbar probe \(from.title)->\(to.title)"
        let baseline = ToolbarProbeSample(window: window)
        let fromReached = store.shownPane == from
        var result = ToolbarProbeResult()
        var switchedAt = ContinuousClock.now

        @MainActor
        func record() {
            let elapsed = switchedAt.duration(to: .now).components
            let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            let sample = ToolbarProbeSample(window: window)
            let issues = result.record(sample, against: baseline)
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
        store.selectPane(to)
        record()
        try? await Task.sleep(until: switchedAt + .seconds(1), clock: .continuous)
        record()

        let toReached = store.shownPane == to
        if !fromReached || !toReached { print("\(label) pane selection failed from=\(fromReached) to=\(toReached)") }
        let passed = !result.sawFailure && fromReached && toReached
        print("\(label) ticks=\(result.ticks) gone=\(result.gone) hidden=\(result.hidden) zeroSize=\(result.zeroSize) alpha0=\(result.alpha0) itemRecreated=\(result.itemRecreated) viewRecreated=\(result.viewRecreated) controlRecreated=\(result.controlRecreated) frameChanges=\(result.frameChanges) maxFrameDelta=\(String(format: "%.3f", result.maxFrameDelta)) \(passed ? "PASS" : "FAIL")")
        return passed
    }
}

private func toolbarSwitcher(in window: NSWindow) -> NSToolbarItem? {
    window.toolbar?.items.first { $0.itemIdentifier.rawValue.contains("session-mode-switcher") }
}

private func segmentedControl(in view: NSView) -> NSSegmentedControl? {
    if let control = view as? NSSegmentedControl { return control }
    return view.subviews.lazy.compactMap(segmentedControl).first
}

private struct ToolbarProbeSample {
    let item: ObjectIdentifier?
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
    var viewRecreated = false
    var controlRecreated = false
    var frameChanges = 0
    var maxFrameDelta: CGFloat = 0
    var sawFailure = false
    var reported = 0

    mutating func record(_ sample: ToolbarProbeSample, against baseline: ToolbarProbeSample) -> [String] {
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
        if let view = sample.view, view != baseline.view {
            viewRecreated = true
            issues.append("view recreated")
        }
        if let control = sample.control, control != baseline.control {
            controlRecreated = true
            issues.append("control recreated")
        }
        if let frame = sample.windowFrame, let start = baseline.windowFrame {
            let delta = max(abs(frame.minX - start.minX), abs(frame.minY - start.minY), abs(frame.width - start.width), abs(frame.height - start.height))
            if delta > 0 { frameChanges += 1 }
            maxFrameDelta = max(maxFrameDelta, delta)
            if delta > 0.5 { issues.append("frame delta \(String(format: "%.3f", delta)) pt") }
        }
        sawFailure = sawFailure || !issues.isEmpty
        return issues
    }
}
#endif
