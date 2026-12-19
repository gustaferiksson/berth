#if DEBUG
import AppKit
import Combine
import GhosttyTerminal
import os
import QuartzCore

@MainActor
private final class ToggleFrameRecorder: NSObject {
    struct Tick {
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
        if let last { ticks.append(Tick(gap: (link.timestamp - last) * 1000, main: main - lastMain, surfaceWidth: shown.surface, scrollWidth: shown.scroll)) }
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
        let toggles: [(name: String, action: () -> Void)] = [
            ("session sidebar", { sidebarSplit?.toggleSidebar(nil) }),
            ("panel", { (AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges).perform(on: store) }),
        ]
        for toggle in toggles {
            for index in 0..<(rounds * 2) {
                let changes = SurfaceFrameCounter(store: store)
                try? await Task.sleep(for: .milliseconds(400))
                _ = PerfCounters.drain()
                let state = toggleSignposter.beginInterval("toggle", "\(toggle.name) \(index.isMultiple(of: 2) ? "first" : "second")")
                recorder.start()
                let mainStart = mainThreadMilliseconds()
                toggle.action()
                try? await Task.sleep(for: .milliseconds(700))
                recorder.stop()
                toggleSignposter.endInterval("toggle", state)
                let mainTotal = mainThreadMilliseconds() - mainStart
                let counts = PerfCounters.drain()
                changes.stop()
                let ticks = recorder.ticks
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
        let dividers = arranged.count - 1
        let moves: [(divider: Int, start: CGFloat, end: CGFloat)] = [
            (0, arranged[0].frame.maxX, 0),
            (dividers - 1, arranged[dividers].frame.minX - split.dividerThickness, split.bounds.width),
        ]
        for (divider, start, end) in moves where abs(start - end) > 40 && start < split.bounds.width - 40 || divider == 0 && start > 40 {
            for round in 0..<rounds {
                let changes = SurfaceFrameCounter(store: store)
                _ = PerfCounters.drain()
                var mains: [Double] = []
                let state = toggleSignposter.beginInterval("toggle", "divider \(divider) round \(round)")
                for step in Array(0...18) + Array((0...18).reversed()) {
                    let position = start + (end - start) * CGFloat(step) / 18
                    let mainStart = mainThreadMilliseconds()
                    split.setPosition(position, ofDividerAt: divider)
                    flushDisplay(window)
                    mains.append(mainThreadMilliseconds() - mainStart)
                    await Task.yield()
                }
                toggleSignposter.endInterval("toggle", state)
                changes.stop()
                let counts = PerfCounters.drain()
                let sorted = mains.sorted()
                let bodies = counts.bodies.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
                print("perf dividersteps divider \(divider) of \(dividers) (\(Int(start)) to \(Int(end)) pt) round \(round): 38 steps, main per step p50 \(String(format: "%.1f", sorted[19])) p90 \(String(format: "%.1f", sorted[34])) max \(String(format: "%.1f", sorted.last ?? 0)) ms, over 8.3 ms \(mains.count(where: { $0 > 8.33 })), surface frames shown \(changes.shown) hidden \(changes.hidden), bodies \(counts.bodies.values.reduce(0, +)) [\(bodies)]")
            }
            split.setPosition(start, ofDividerAt: divider)
            flushDisplay(window)
            try? await Task.sleep(for: .milliseconds(300))
        }
    }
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
