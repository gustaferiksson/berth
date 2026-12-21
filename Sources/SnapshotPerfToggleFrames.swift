#if DEBUG
import AppKit
import Combine
import GhosttyTerminal
import os
import QuartzCore

@MainActor
private final class ToggleFrameRecorder: NSObject {
    struct Tick {
        let start: Double
        let gap: Double
        let main: Double
        let surfaceWidth: Int
        let scrollWidth: Int
    }

    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var lastMain = 0.0
    private let widths: () -> (surface: Int, scroll: Int)
    private(set) var ticks: [Tick] = []
    private(set) var period = 0.0

    init(widths: @escaping () -> (surface: Int, scroll: Int)) {
        self.widths = widths
    }

    func start() {
        ticks = []
        last = CACurrentMediaTime()
        lastMain = Snapshot.mainThreadMilliseconds()
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        period = link.duration * 1000
        let main = Snapshot.mainThreadMilliseconds()
        let shown = widths()
        if let last { ticks.append(Tick(start: last * 1_000_000, gap: (link.timestamp - last) * 1000, main: main - lastMain, surfaceWidth: shown.surface, scrollWidth: shown.scroll)) }
        last = link.timestamp
        lastMain = main
    }
}

extension Snapshot {
    private static let toggleSignposter = OSSignposter(subsystem: "com.berth.snapshot", category: .pointsOfInterest)
    @MainActor private static var measuredToggleFrames = false

    @MainActor
    static func measureToggleFrames(store: Store, window: NSWindow, rounds: Int) async {
        guard !measuredToggleFrames else { return }

        measuredToggleFrames = true
        let sidebarSplit = window.contentView.flatMap(sidebarSplitController)
        if UserDefaults.standard.string(forKey: "snapshotPerfToggleShows") == "terminal",
           let shell = store.tabs.last(where: { $0.parentTabID == nil && !store.conversationTabIDs.contains($0.id) }) {
            store.activate(.tab(shell.id))
            try? await Task.sleep(for: .seconds(1))
        }
        let recorder = ToggleFrameRecorder {
            let surface = store.tabs.first(where: \.terminal.isSurfaceVisible)?.terminal.attachedPlatformView?.frame.width ?? 0
            let scroll = tallestScrollView(in: window)?.frame.width ?? 0
            return (Int(surface), Int(scroll))
        }
        let only = UserDefaults.standard.string(forKey: "snapshotPerfToggles")?.split(separator: ",").map(String.init)
        let countsHostingLayouts = UserDefaults.standard.bool(forKey: "snapshotPerfHostingLayouts")
        let tracksInvalidations = UserDefaults.standard.bool(forKey: "snapshotPerfHostingInvalidations")
        if countsHostingLayouts { berth_hosting_layouts_install(tracksInvalidations) }
        let toggles: [(name: String, action: () -> Void)] = [
            ("session sidebar", { sidebarSplit?.toggleSidebar(nil) }),
            ("panel", { (AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges).perform(on: store) }),
        ]
        for toggle in toggles where only?.contains(where: toggle.name.hasSuffix) != false {
            for index in 0..<(rounds * 2) {
                let changes = SurfaceFrameCounter(store: store)
                try? await Task.sleep(for: .milliseconds(400))
                _ = PerfCounters.drain()
                if countsHostingLayouts {
                    _ = berth_hosting_layouts_drain()
                    _ = berth_hosting_invalidations_drain()
                }
                let state = toggleSignposter.beginInterval("toggle", "\(toggle.name) \(index.isMultiple(of: 2) ? "first" : "second")")
                let samplePath = UserDefaults.standard.string(forKey: "snapshotPerfSample")
                if samplePath != nil { berth_sampler_begin() }
                recorder.start()
                let mainStart = mainThreadMilliseconds()
                toggle.action()
                try? await Task.sleep(for: .milliseconds(700))
                recorder.stop()
                toggleSignposter.endInterval("toggle", state)
                let mainTotal = mainThreadMilliseconds() - mainStart
                if countsHostingLayouts { print("perf hosting layouts \(toggle.name) \(index): \(berth_hosting_layouts_drain())") }
                if tracksInvalidations { print("perf hosting invalidations \(toggle.name) \(index):\n  \(berth_hosting_invalidations_drain())") }
                let counts = PerfCounters.drain()
                changes.stop()
                let ticks = recorder.ticks
                if let samplePath {
                    let label = "\(toggle.name.filter(\.isLetter))\(index)"
                    for tick in ticks where tick.main > 1000.0 / 120 {
                        print("perf toggle frame \(label) \(Int(tick.start)) \(Int(tick.start + tick.gap * 1000)) \(String(format: "%.2f", tick.main))")
                    }
                    berth_sampler_dump("\(samplePath)-\(label).txt")
                }
                let period = recorder.period > 0 ? recorder.period : 1000.0 / 120
                let dropped = ticks.reduce(0) { $0 + max(0, Int(($1.gap / period).rounded()) - 1) }
                let mains = ticks.map(\.main).sorted()
                let bodies = counts.bodies.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
                let row: [String: Any] = [
                    "toggle": toggle.name, "direction": index.isMultiple(of: 2) ? "first" : "second", "periodMs": period,
                    "ticks": ticks.count, "droppedFrames": dropped, "maxGapMs": ticks.map(\.gap).max() ?? 0,
                    "mainPerTickP50": mains.isEmpty ? 0 : mains[mains.count / 2], "mainPerTickP95": mains.isEmpty ? 0 : mains[mains.count * 95 / 100],
                    "mainPerTickMax": mains.last ?? 0, "mainTotalMs": mainTotal,
                    "surfaceWidths": Set(ticks.map(\.surfaceWidth)).count, "scrollWidths": Set(ticks.map(\.scrollWidth)).count,
                    "surfaceFramesShown": changes.shown, "surfaceFramesHidden": changes.hidden, "gridResizes": changes.grids,
                    "bodyEvals": counts.bodies.values.reduce(0, +), "topBodies": bodies,
                    "notifications": counts.notifications.values.reduce(0, +),
                    "trace": ticks.map { String(format: "%.0f/%.1f/%d/%d", $0.gap, $0.main, $0.surfaceWidth, $0.scrollWidth) }.joined(separator: " "),
                ]
                if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), let json = String(data: data, encoding: .utf8) { print("perf toggleframes \(json)") }
            }
        }
    }
}

@MainActor
extension Snapshot {
    static func startTerminalStream(store: Store) async {
        guard let shell = store.tabs.last(where: { $0.parentTabID == nil && !store.conversationTabIDs.contains($0.id) }) else { return print("perf termstream: no terminal tab") }

        store.activate(.tab(shell.id))
        try? await Task.sleep(for: .seconds(1))
        _ = shell.terminal.paste(text: "while :; do date; sleep 0.05; done")
        shell.terminal.sendKey(.enter)
        try? await Task.sleep(for: .seconds(1))
        print("perf termstream: streaming in \(shell.terminal.title)")
    }

    static func measureDividerSteps(store: Store, window: NSWindow, rounds: Int) async {
        if UserDefaults.standard.string(forKey: "snapshotPerfToggleShows") == "terminal",
           let shell = store.tabs.last(where: { $0.parentTabID == nil && !store.conversationTabIDs.contains($0.id) }) {
            store.activate(.tab(shell.id))
            try? await Task.sleep(for: .seconds(1))
        }
        guard let split = window.contentView.flatMap(sidebarSplitController)?.splitView else { return print("perf dividersteps: no split view") }

        let arranged = split.arrangedSubviews
        print("perf dividersteps arranged \(arranged.map { "\(Int($0.frame.minX))+\(Int($0.frame.width))\($0.isHidden ? " hidden" : "")" }.joined(separator: ", ")) in \(Int(split.bounds.width))")
        // The sidebar floats over a full-width detail, so only its own divider moves; dragging it to 0 collapses it.
        let start = arranged[0].frame.maxX
        guard start > 40 else { return print("perf dividersteps: sidebar collapsed") }

        for round in 0..<rounds {
            let changes = SurfaceFrameCounter(store: store)
            _ = PerfCounters.drain()
            var mains: [Double] = []
            let state = toggleSignposter.beginInterval("toggle", "sidebar divider round \(round)")
            let samplePath = UserDefaults.standard.string(forKey: "snapshotPerfSample")
            if samplePath != nil { berth_sampler_begin() }
            for step in Array(0...18) + Array((0...18).reversed()) {
                let mainStart = mainThreadMilliseconds()
                let wallStart = samplerMicroseconds(mach_absolute_time())
                split.setPosition(start * CGFloat(18 - step) / 18, ofDividerAt: 0)
                flushDisplay(window)
                mains.append(mainThreadMilliseconds() - mainStart)
                if samplePath != nil, let main = mains.last, main > 1000.0 / 120 { print("perf toggle frame divider\(round) \(wallStart) \(samplerMicroseconds(mach_absolute_time())) \(String(format: "%.2f", main))") }
                await Task.yield()
            }
            if let samplePath { berth_sampler_dump("\(samplePath)-divider\(round).txt") }
            toggleSignposter.endInterval("toggle", state)
            changes.stop()
            let counts = PerfCounters.drain()
            let sorted = mains.sorted()
            let bodies = counts.bodies.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            let row: [String: Any] = [
                "toggle": "sidebar divider \(Int(start)) to 0 pt", "direction": "round \(round)", "steps": mains.count,
                "droppedFrames": mains.count(where: { $0 > 1000.0 / 120 }), "mainPerTickP50": sorted[sorted.count / 2], "mainPerTickP95": sorted[sorted.count * 95 / 100], "mainPerTickMax": sorted.last ?? 0,
                "surfaceFramesShown": changes.shown, "surfaceFramesHidden": changes.hidden, "bodyEvals": counts.bodies.values.reduce(0, +), "topBodies": bodies,
                "trace": mains.map { String(format: "%.1f", $0) }.joined(separator: " "),
            ]
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), let json = String(data: data, encoding: .utf8) { print("perf dividersteps \(json)") }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    static func measureDividerDrag(window: NSWindow) async {
        guard let controller = window.contentView.flatMap(sidebarSplitController),
              let detail = window.contentView.flatMap({ firstView(in: $0) { $0.identifier?.rawValue == "terminalSplit" } })
        else { return print("perf dividerdrag: no split view") }

        let split = controller.splitView
        let arranged = split.arrangedSubviews
        print("perf dividerdrag arranged \(zip(controller.splitViewItems, arranged).map { "\($0.behavior.rawValue):\(Int($1.frame.minX))+\(Int($1.frame.width))" }.joined(separator: ", ")) in \(Int(split.bounds.width))")
        try? await Task.sleep(for: .seconds(1))
        SettleTask.simulatesDrag = true
        defer { SettleTask.simulatesDrag = false }

        let widths = Array(0...18).map { 220 + 220 * CGFloat($0) / 18 }
        var sweeps = [DragSweep(name: "sidebar", split: split, divider: 0, column: arranged[0], positions: widths + widths.reversed(), edge: \.minX, columnEdge: \.maxX, content: isColumnContent)]
        let inspectorSplit = window.contentView.flatMap { firstView(in: $0) { (($0 as? NSSplitView)?.delegate as? NSSplitViewController)?.splitViewItems.last?.behavior == .inspector } } as? NSSplitView
        if let inspectorSplit, let inspector = inspectorSplit.arrangedSubviews.last {
            print("perf dividerdrag inspector split \(inspectorSplit.arrangedSubviews.map { "\(Int($0.frame.minX))+\(Int($0.frame.width))\($0.isHidden ? " hidden" : "")" }.joined(separator: ", ")) in \(Int(inspectorSplit.bounds.width))")
            let positions = (widths + widths.reversed()).map { inspectorSplit.bounds.width - inspectorSplit.dividerThickness - $0 }
            sweeps.append(DragSweep(name: "inspector", split: inspectorSplit, divider: inspectorSplit.arrangedSubviews.count - 2, column: inspector, positions: positions, edge: \.maxX, columnEdge: \.minX, content: isColumnContent))
        }
        for sweep in sweeps {
            var samples: [(divider: CGFloat, detail: CGFloat, detailNext: CGFloat, column: CGFloat, content: CGFloat, contentNext: CGFloat)] = []
            for position in sweep.positions {
                sweep.split.setPosition(position, ofDividerAt: sweep.divider)
                flushDisplay(window)
                let detailEdge = detail.convert(detail.bounds, to: nil)[keyPath: sweep.edge]
                let content = firstView(in: sweep.column, where: sweep.content).map { ($0.enclosingScrollView ?? $0).frame.width } ?? 0
                await Task.yield()
                flushDisplay(window)
                let detailNext = detail.convert(detail.bounds, to: nil)[keyPath: sweep.edge]
                let contentNext = firstView(in: sweep.column, where: sweep.content).map { ($0.enclosingScrollView ?? $0).frame.width } ?? 0
                let divider = sweep.column.convert(sweep.column.bounds, to: nil)[keyPath: sweep.columnEdge]
                samples.append((divider, detailEdge, detailNext, sweep.column.frame.width, content, contentNext))
            }
            let moves = zip(samples, samples.dropFirst())
            let detailMisses = moves.count { abs(($1.detail - $0.detail) - ($1.divider - $0.divider)) > 1 }
            let contentMisses = samples.count { abs($0.content - $0.column) > 1 }
            let row: [String: Any] = [
                "divider": sweep.name, "steps": samples.count, "dividerTravel": Int((samples.map(\.divider).max() ?? 0) - (samples.map(\.divider).min() ?? 0)),
                "detailMisses": detailMisses, "contentMisses": contentMisses,
                "trace": samples.map { String(format: "%.0f/%.0f/%.0f/%.0f/%.0f/%.0f", $0.divider, $0.detail, $0.detailNext, $0.column, $0.content, $0.contentNext) }.joined(separator: " "),
            ]
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), let json = String(data: data, encoding: .utf8) { print("perf dividerdrag \(json)") }
            try? await Task.sleep(for: .milliseconds(300))
        }
        await dragSidebarClosed(controller: controller, detail: detail, window: window)
    }

    private static func dragSidebarClosed(controller: NSSplitViewController, detail: NSView, window: NSWindow) async {
        let column = controller.splitView.arrangedSubviews[0]
        var misses = 0
        var steps = 0
        var collapsed = false
        for position in Array(stride(from: 300.0, through: 0, by: -30)) + Array(stride(from: 0.0, through: 300, by: 30)) {
            controller.splitView.setPosition(position, ofDividerAt: 0)
            flushDisplay(window)
            steps += 1
            collapsed = collapsed || controller.splitViewItems[0].isCollapsed
            guard !controller.splitViewItems[0].isCollapsed, column.frame.width >= 220 else { continue }

            let edge = column.convert(column.bounds, to: nil).maxX
            if abs(detail.convert(detail.bounds, to: nil).minX - edge - 8) > 1 { misses += 1 }
        }
        try? await Task.sleep(for: .milliseconds(300))
        let restored = !controller.splitViewItems[0].isCollapsed && column.frame.width >= 220
        let row: [String: Any] = ["divider": "sidebar to 0 and back", "steps": steps, "dividerTravel": 300, "detailMisses": misses, "contentMisses": 0, "collapsed": collapsed, "restored": restored, "restoredWidth": Int(column.frame.width)]
        if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), let json = String(data: data, encoding: .utf8) { print("perf dividerdrag \(json)") }
    }

    private static func isColumnContent(_ view: NSView) -> Bool {
        view is NSTableView || String(describing: type(of: view)).contains("PanelContent")
    }

    private static func firstView(in root: NSView, where matches: (NSView) -> Bool) -> NSView? {
        var views = [root]
        while !views.isEmpty {
            let view = views.removeFirst()
            if matches(view) { return view }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }
}

private struct DragSweep {
    let name: String
    let split: NSSplitView
    let divider: Int
    let column: NSView
    let positions: [CGFloat]
    let edge: KeyPath<CGRect, CGFloat>
    let columnEdge: KeyPath<CGRect, CGFloat>
    let content: (NSView) -> Bool
}

@MainActor
private final class SurfaceFrameCounter {
    private(set) var shown = 0
    private(set) var hidden = 0
    private(set) var grids = 0
    private var observers: [any NSObjectProtocol] = []
    private var gridWatches: [AnyCancellable] = []

    init(store: Store) {
        observers = store.tabs.compactMap { tab in
            tab.terminal.attachedPlatformView.map { view in
                NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { if tab.terminal.isSurfaceVisible { self?.shown += 1 } else { self?.hidden += 1 } }
                }
            }
        }
        gridWatches = store.tabs.map { tab in
            tab.terminal.$surfaceSize.removeDuplicates().dropFirst().sink { [weak self] _ in
                if tab.terminal.isSurfaceVisible { self?.grids += 1 }
            }
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        gridWatches = []
    }
}
#endif
