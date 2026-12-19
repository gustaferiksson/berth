#if DEBUG
import AppKit
import BerthCore
import QuartzCore

private struct RenderFrame {
    let start: UInt64
    let end: UInt64
    let wall: Double
    let main: Double
}

enum RenderMotion {
    case momentum(down: Bool)
    case jump(seconds: Double)
}

private final class WakeupCount: @unchecked Sendable {
    var value = 0
}

@MainActor
private final class RenderPacer: NSObject {
    static let period = 1.0 / 120

    private let window: NSWindow
    private let scroll: NSScrollView
    private let motions: [RenderMotion]
    private let launch: Double
    private var index = 0
    private var motionStart = ContinuousClock.now
    private var motionFrames = 0
    private var lastTick: ContinuousClock.Instant?
    private var velocity: Double
    private var timer: Timer?
    private var link: CADisplayLink?
    private var lastLink: CFTimeInterval?
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var frames: [RenderFrame] = []
    private(set) var linkGaps: [Double] = []
    private(set) var linkPeriod = 0.0
    private(set) var travel: CGFloat = 0
    private(set) var unfinished = 0

    init(window: NSWindow, scroll: NSScrollView, motions: [RenderMotion]) {
        let speed = UserDefaults.standard.double(forKey: "snapshotPerfFlingSpeed")
        self.window = window
        self.scroll = scroll
        self.motions = motions
        launch = speed > 0 ? speed : 16_000
        velocity = launch
    }

    func run() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            motionStart = .now
            let timer = Timer(timeInterval: Self.period, target: self, selector: #selector(fire), userInfo: nil, repeats: true)
            timer.tolerance = 0
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            link = NSScreen.main?.displayLink(target: self, selector: #selector(displayed))
            link?.add(to: .main, forMode: .common)
        }
    }

    private func advance() {
        index += 1
        motionStart = .now
        motionFrames = 0
        lastTick = nil
        velocity = launch
        guard index >= motions.count else { return }

        timer?.invalidate()
        link?.invalidate()
        continuation?.resume()
        continuation = nil
    }

    @objc private func displayed(_ link: CADisplayLink) {
        linkPeriod = link.duration
        if let lastLink { linkGaps.append((link.timestamp - lastLink) * 1000) }
        lastLink = link.timestamp
    }

    @objc private func fire() {
        guard index < motions.count else { return }

        let now = ContinuousClock.now
        let elapsed = Snapshot.milliseconds(now - motionStart) / 1000
        let interval = lastTick.map { Snapshot.milliseconds(now - $0) / 1000 } ?? Self.period
        lastTick = now
        let start = mach_absolute_time()
        let mainStart = Snapshot.mainThreadMilliseconds()
        let clip = scroll.contentView
        if case let .jump(seconds) = motions[index] {
            guard elapsed < seconds else { return advance() }

            if motionFrames == 0 { ConversationProbe.scrollToLatest?() }
        }
        if case let .momentum(down) = motions[index] {
            guard let ends = Snapshot.scrollEndpoints(scroll), elapsed < 600 else {
                unfinished += 1
                return advance()
            }

            let target = down ? ends.bottom : ends.top
            let y = clip.bounds.minY
            guard abs(target - y) > 1 else { return advance() }

            velocity *= pow(0.998, interval * 1000)
            if velocity < launch / 4 { velocity = launch }
            let step = min(CGFloat(velocity * interval), abs(target - y))
            travel += step
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y + (target > y ? step : -step)))
            scroll.reflectScrolledClipView(clip)
        }
        Snapshot.flushDisplay(window)
        motionFrames += 1
        let begin = Snapshot.samplerMicroseconds(start)
        let end = Snapshot.samplerMicroseconds(mach_absolute_time())
        frames.append(RenderFrame(start: begin, end: end, wall: Double(end - begin) / 1000, main: Snapshot.mainThreadMilliseconds() - mainStart))
    }
}

extension Snapshot {
    private static let renderBudget = 1000.0 / 120

    private static let timebase = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return base
    }()

    static func samplerMicroseconds(_ ticks: UInt64) -> UInt64 {
        ticks * UInt64(timebase.numer) / UInt64(timebase.denom) / 1000
    }

    private static func loadAverage() -> Double {
        var load = [0.0, 0.0, 0.0]
        getloadavg(&load, 3)
        return (load[0] * 100).rounded() / 100
    }

    private static func powerWakeups() -> Int {
        var info = task_power_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &count) } }
        return Int(info.task_interrupt_wakeups + info.task_platform_idle_wakeups)
    }

    private static func columnWidth(in window: NSWindow) -> CGFloat {
        var views = window.contentView.map { [$0] } ?? []
        var widest: CGFloat = 0
        while let view = views.popLast() {
            if view is ConversationNSTextView { widest = max(widest, view.frame.width) }
            views.append(contentsOf: view.subviews)
        }
        return widest
    }

    private static func reportRender(_ step: String, _ pacer: RenderPacer, counts: (bodies: [String: Int], notifications: [String: Int])) {
        let frames = pacer.frames
        guard !frames.isEmpty else { conversationPerfFailure("\(step) recorded no frames") }

        let intervals = zip(frames.dropFirst(), frames).map { Double($0.end - $1.end) / 1000 }
        let missed = intervals.reduce(0) { $0 + max(0, Int(($1 / renderBudget).rounded()) - 1) }
        let seconds = Double(frames[frames.count - 1].end - frames[0].start) / 1_000_000
        let linkMissed = pacer.linkGaps.count { $0 > pacer.linkPeriod * 1500 }
        let extra: [String: Any] = [
            "frameCount": frames.count, "over8Ms": frames.count { $0.wall > renderBudget }, "over16Ms": frames.count { $0.wall > 2 * renderBudget },
            "mainOver8Ms": frames.count { $0.main > renderBudget }, "mainP95Ms": percentile95(frames.map(\.main)), "intervalP95Ms": percentile95(intervals), "missedTicks": missed,
            "travelPt": Int(pacer.travel), "seconds": (seconds * 10).rounded() / 10, "displayHz": pacer.linkPeriod > 0 ? (1 / pacer.linkPeriod).rounded() : 0,
            "displayFramesMissed": linkMissed, "displayFrames": pacer.linkGaps.count, "load1": loadAverage(),
        ]
        reportPerfRow(step, wall: frames.map(\.wall), main: frames.map(\.main), counts: [counts], actions: frames.count, extra: extra)
        guard UserDefaults.standard.string(forKey: "snapshotPerfSample") != nil else { return }

        for frame in frames.sorted(by: { $0.wall > $1.wall }).prefix(400) where frame.wall > renderBudget {
            print("perf render frame \(step.filter { $0.isLetter || $0.isNumber }) \(frame.start) \(frame.end) \(String(format: "%.2f", frame.wall))")
        }
    }

    @MainActor
    static func paced(_ step: String, window: NSWindow, scroll: NSScrollView, motions: [RenderMotion]) async {
        if UserDefaults.standard.string(forKey: "snapshotPerfSample") != nil { berth_sampler_begin() }
        _ = PerfCounters.drain()
        let pacer = RenderPacer(window: window, scroll: scroll, motions: motions)
        await pacer.run()
        guard pacer.unfinished == 0 else { conversationPerfFailure("\(step) stopped before the end of the transcript") }

        reportRender(step, pacer, counts: PerfCounters.drain())
    }

    @MainActor
    static func measureWakeups(_ label: String, seconds: Int) async {
        let wakeups = WakeupCount()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, _ in wakeups.value += 1 }
        try? await Task.sleep(for: .seconds(2))
        _ = PerfCounters.drain()
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        let processWakeups = powerWakeups()
        let mainStart = mainThreadMilliseconds()
        let processStart = cpuMilliseconds()
        let start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(seconds))
        let wall = milliseconds(ContinuousClock.now - start)
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        let extra: [String: Any] = [
            "mainWakeupsPerSecond": (Double(wakeups.value) / Double(seconds) * 10).rounded() / 10,
            "processWakeupsPerSecond": (Double(powerWakeups() - processWakeups) / Double(seconds) * 10).rounded() / 10,
            "load1": loadAverage(), "footprintMB": memory().footprint / 1_048_576,
        ]
        reportPerfRow(label, wall: [wall], main: [mainThreadMilliseconds() - mainStart], process: cpuMilliseconds() - processStart, counts: [PerfCounters.drain()], seconds: Double(seconds), extra: extra)
    }

    @MainActor
    static func measureResize(window: NSWindow) async {
        let height = window.contentLayoutRect.height
        let startWidth = window.contentLayoutRect.width
        var rows: [CGFloat: (wall: [Double], main: [Double], settle: [Double])] = [:]
        let widths: [CGFloat] = [1000, 850, startWidth]
        for _ in 0..<3 {
            for width in widths {
                let mainStart = mainThreadMilliseconds()
                let start = ContinuousClock.now
                window.setContentSize(NSSize(width: width, height: height))
                flushDisplay(window)
                let wall = milliseconds(ContinuousClock.now - start)
                let main = mainThreadMilliseconds() - mainStart
                try? await Task.sleep(for: .milliseconds(500))
                rows[width, default: ([], [], [])].wall.append(wall)
                rows[width, default: ([], [], [])].main.append(main)
                rows[width, default: ([], [], [])].settle.append(mainThreadMilliseconds() - mainStart)
            }
        }
        for width in widths {
            guard let row = rows[width] else { continue }

            window.setContentSize(NSSize(width: width, height: height))
            flushDisplay(window)
            let extra: [String: Any] = ["firstWallMs": row.wall[0], "firstMainMs": row.main[0], "settleMainMs": median(row.settle), "columnPt": Int(columnWidth(in: window)), "load1": loadAverage()]
            reportPerfRow("resize window to \(Int(width)) pt", wall: row.wall, main: row.main, counts: [PerfCounters.drain()], extra: extra)
        }
        window.setContentSize(NSSize(width: startWidth, height: height))
        flushDisplay(window)
    }

    @MainActor
    private static func saveRenderShots(_ window: NSWindow, _ scroll: NSScrollView) async {
        guard UserDefaults.standard.bool(forKey: "snapshotPerfRenderShots"), let output = UserDefaults.standard.string(forKey: "snapshot") else { return }

        for fraction in [0.5, 0.944, 0.949] {
            guard let ends = scrollEndpoints(scroll) else { return }

            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: ends.top + (ends.bottom - ends.top) * fraction))
            scroll.reflectScrolledClipView(scroll.contentView)
            flushDisplay(window)
            try? await Task.sleep(for: .seconds(1))
            flushDisplay(window)
            guard let image = image(of: window) else { continue }

            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(output).render-\(Int(fraction * 1000)).png"))
        }
    }

    @MainActor
    private static func scrollToEdge(_ window: NSWindow, _ scroll: NSScrollView, top: Bool) async {
        let clip = scroll.contentView
        _ = await waitForConversationDisplay(window: window, label: top ? "transcript top" : "transcript bottom") {
            guard let ends = scrollEndpoints(scroll) else { return false }

            let target = top ? ends.top : ends.bottom
            if abs(clip.bounds.minY - target) <= 2 { return true }

            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            scroll.reflectScrolledClipView(clip)
            return false
        }
        try? await Task.sleep(for: .seconds(1))
        flushDisplay(window)
    }

    @MainActor
    static func measureConversationRender(store _: Store, model: ConversationModel, window: NSWindow, open: (wall: Double, main: Double)) async {
        reportPerfRow("open conversation, first layout at the bottom", wall: [open.wall], main: [open.main], counts: [PerfCounters.drain()], extra: ["load1": loadAverage(), "turns": model.turns.count, "footprintMB": memory().footprint / 1_048_576])

        ConversationProbe.pausesAutoLoad = true
        let loadMain = mainThreadMilliseconds()
        let loadStart = ContinuousClock.now
        while model.earlierStart != nil {
            guard let load = ConversationProbe.loadEarlier else { conversationPerfFailure("the transcript has no Show Earlier probe") }

            await load()
        }
        _ = await waitForConversationDisplay(window: window, label: "all turns") { true }
        let loadWall = milliseconds(ContinuousClock.now - loadStart)
        guard model.turns.count >= heavyConversationTurns else { conversationPerfFailure("loaded \(model.turns.count) of \(heavyConversationTurns) turns") }
        guard let scroll = tallestScrollView(in: window), let ends = scrollEndpoints(scroll) else { conversationPerfFailure("could not find the transcript scroll view") }

        let loaded = memory()
        reportPerfRow("load every earlier turn", wall: [loadWall], main: [mainThreadMilliseconds() - loadMain], counts: [PerfCounters.drain()], extra: [
            "turns": model.turns.count, "documentPt": Int(scroll.documentView?.frame.height ?? 0), "travelPt": Int(abs(ends.bottom - ends.top)),
            "columnPt": Int(columnWidth(in: window)), "footprintMB": loaded.footprint / 1_048_576, "residentMB": loaded.resident / 1_048_576, "load1": loadAverage(),
        ])

        await saveRenderShots(window, scroll)
        await scrollToEdge(window, scroll, top: true)
        await waitForProfiler()
        await paced("momentum scroll, first pass", window: window, scroll: scroll, motions: [.momentum(down: true), .momentum(down: false)])
        await paced("momentum scroll, second pass", window: window, scroll: scroll, motions: [.momentum(down: true), .momentum(down: false)])
        await scrollToEdge(window, scroll, top: true)
        await paced("jump to the end", window: window, scroll: scroll, motions: [.jump(seconds: 1)])
        if let ends = scrollEndpoints(scroll) { print("perf render jump to the end: \(Int(abs(scroll.contentView.bounds.minY - ends.bottom))) pt from the bottom after 1 s") }
        let after = memory()
        print("perf render memory after scrolling: footprint \(after.footprint / 1_048_576) MB, resident \(after.resident / 1_048_576) MB")
        await scrollToEdge(window, scroll, top: false)

        let seconds = max(UserDefaults.standard.integer(forKey: "snapshotPerfIdleSeconds"), 20)
        await measureWakeups("idle after scrolling", seconds: seconds)
        guard let live = try? startTranscriptStreaming(model: model, interval: .seconds(1)) else { conversationPerfFailure("could not stream the transcript") }

        await measureWakeups("idle with the open session streaming", seconds: seconds)
        live.cancel()
        await scrollToEdge(window, scroll, top: false)
        await measureResize(window: window)
        ConversationProbe.pausesAutoLoad = false
    }

    @MainActor
    static func measurePalette(store: Store, window: NSWindow, rounds: Int) async {
        forceKeyWindow(window)
        let reset = { (_: Int) async in
            store.launcherMode = nil
            window.makeFirstResponder(nil)
            try? await Task.sleep(for: .milliseconds(300))
        }
        await perfStep("command palette open to focused field", window: window, repeats: rounds * 4, prepare: reset) { _ in
            AppAction.commandPalette.perform(on: store)
            let deadline = ContinuousClock.now + .seconds(2)
            while (window.firstResponder as? NSTextView)?.isFieldEditor != true, ContinuousClock.now < deadline {
                flushDisplay(window)
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        store.launcherMode = nil
        try? await Task.sleep(for: .milliseconds(300))
    }

    @MainActor
    private static func diffScrollView(in window: NSWindow) -> NSScrollView? {
        var views = window.contentView.map { [$0] } ?? []
        var tallest: NSScrollView?
        while let view = views.popLast() {
            if let text = view as? ReviewTextView, text.string.count > 1000, let scroll = text.enclosingScrollView,
               (scroll.documentView?.frame.height ?? 0) > (tallest?.documentView?.frame.height ?? 0) { tallest = scroll }
            views.append(contentsOf: view.subviews)
        }
        return tallest
    }

    @MainActor private static var measuredReviewDiff = false

    @MainActor
    static func reviewSides(in window: NSWindow, views: [NSView]) async -> [ReviewTextView] {
        let sides = views.compactMap { $0 as? ReviewTextView }
        guard sides.contains(where: \.isLayingOutWraps) else { return sides }

        _ = await waitForConversationDisplay(window: window, label: "wrapped diff") { !sides.contains(where: \.isLayingOutWraps) }
        return sides
    }

    @MainActor
    static func measureReviewDiff(store: Store, window: NSWindow, rounds: Int, steps: [Substring]) async {
        guard !measuredReviewDiff else { return }

        measuredReviewDiff = true
        guard let model = store.reviewModel, let document = model.selectedDocument else { conversationPerfFailure("Review has no open diff") }

        _ = await waitForConversationDisplay(window: window, label: "diff text") { diffScrollView(in: window) != nil }
        if steps.contains("diffopen") {
            let close = { (_: Int) async in
                store.closeDiff()
                try? await Task.sleep(for: .milliseconds(400))
            }
            await perfStep("open Review diff", window: window, repeats: rounds * 4, prepare: close) { _ in
                model.open(document)
                let deadline = ContinuousClock.now + .seconds(3)
                while diffScrollView(in: window) == nil, ContinuousClock.now < deadline {
                    flushDisplay(window)
                    try? await Task.sleep(for: .milliseconds(1))
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        guard steps.contains("diffscroll") else { return }
        guard let scroll = diffScrollView(in: window), let ends = scrollEndpoints(scroll) else { conversationPerfFailure("could not find the diff scroll view") }

        print("perf review diff: \(document.path), travel \(Int(abs(ends.bottom - ends.top))) pt")
        await scrollToEdge(window, scroll, top: true)
        await waitForProfiler()
        await paced("Review diff momentum scroll, first pass", window: window, scroll: scroll, motions: [.momentum(down: true), .momentum(down: false)])
        await paced("Review diff momentum scroll, second pass", window: window, scroll: scroll, motions: [.momentum(down: true), .momentum(down: false)])
    }
}
#endif
