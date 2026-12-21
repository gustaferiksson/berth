#if DEBUG
import AppKit
import BerthCore
import BerthUI
import GhosttyTerminal
import os
import SwiftUI

private final class SurfaceFrameChanges: @unchecked Sendable {
    var hidden = 0
    var shown = 0
}

extension Snapshot {
    static func conversationPerfFailure(_ message: String) -> Never {
        FileHandle.standardError.write(Data("perf conversation error: \(message)\n".utf8))
        ProcessAncestry.hangUpDescendants()
        exit(1)
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let elapsed = duration.components
        return Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    }

    static func flushDisplay(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    static func mainThreadMilliseconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000
    }

    static func cpuMilliseconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let seconds = { (time: timeval) in Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return (seconds(usage.ru_utime) + seconds(usage.ru_stime)) * 1000
    }

    static func sidebarSplitController(in view: NSView) -> NSSplitViewController? {
        let controller = (view as? NSSplitView)?.delegate as? NSSplitViewController
        if let controller, controller.splitViewItems.contains(where: { $0.behavior == .sidebar }) { return controller }

        return view.subviews.lazy.compactMap(sidebarSplitController).first
    }

    static func tallestScrollView(in window: NSWindow) -> NSScrollView? {
        guard let content = window.contentView else { return nil }

        var views = [content]
        var tallest: NSScrollView?
        while let view = views.popLast() {
            guard !view.isHidden, view.alphaValue > 0 else { continue }

            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               document.frame.height > (tallest?.documentView?.frame.height ?? 0) { tallest = scroll }
            views.append(contentsOf: view.subviews)
        }
        return tallest
    }

    @MainActor
    static func scrollSidebarToEnd(window: NSWindow) async {
        let defaults = UserDefaults.standard
        let fraction = CGFloat(min(defaults.double(forKey: "snapshotSidebarScrollFraction"), 1))
        guard fraction > 0 || defaults.bool(forKey: "snapshotSidebarScrollEnd") else { return }

        try? await Task.sleep(for: .seconds(2))
        guard let scroll = tallestScrollView(in: window) else { return }

        for _ in 0..<3 {
            let clip = scroll.contentView
            let travel = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            let y = fraction > 0 ? travel * fraction : 1_000_000
            let target = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size))
            clip.scroll(to: target.origin)
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(400))
        }

        let backdropFrames = scroll.subviews.filter { view in
            guard String(describing: type(of: view)) == "BackdropView" else { return false }

            let frame = view.frame
            return scroll.isFlipped ? frame.maxY == scroll.bounds.height : frame.minY == 0
        }.map(\.frame)
        print("sidebar scroll end: bottom inset \(scroll.contentView.contentInsets.bottom), document height \(scroll.documentView?.frame.height ?? 0), clip height \(scroll.contentView.bounds.height)")
        print("sidebar footer backdrop: \(backdropFrames.isEmpty ? "PASS" : "FAIL"), \(backdropFrames.count) bottom backdrop views \(backdropFrames)")
        try? await Task.sleep(for: .milliseconds(500))
    }

    static func scrollEndpoints(_ scroll: NSScrollView) -> (top: CGFloat, bottom: CGFloat)? {
        guard let document = scroll.documentView else { return nil }

        let clip = scroll.contentView
        let bounds = clip.bounds
        let rect = clip.documentRect
        let low = clip.constrainBoundsRect(bounds.offsetBy(dx: 0, dy: rect.minY - bounds.maxY - clip.contentInsets.top)).minY
        let high = clip.constrainBoundsRect(bounds.offsetBy(dx: 0, dy: rect.maxY - bounds.minY + clip.contentInsets.bottom)).minY
        return document.isFlipped ? (low, high) : (high, low)
    }

    private static func reportPerformance(_ label: String, _ times: [Double], _ cpu: Double) {
        let sorted = times.sorted()
        print("perf \(label): \(sorted.count) steps, main thread median \(String(format: "%.1f", sorted[sorted.count / 2])) ms, max \(String(format: "%.1f", sorted.last ?? 0)) ms, total \(String(format: "%.0f", sorted.reduce(0, +))) ms, process CPU \(String(format: "%.0f", cpu)) ms")
    }

    @MainActor
    private static func sampleHitches(from start: ContinuousClock.Instant, for duration: Duration = .milliseconds(250)) async -> (longest: Double, hitches: Int) {
        let deadline = start + duration
        var previous = start
        var longest = Duration.zero
        var hitches = 0
        while previous < deadline, !Task.isCancelled {
            try? await Task.sleep(until: min(previous + .milliseconds(4), deadline), tolerance: .zero, clock: .continuous)
            let now = ContinuousClock.now
            let gap = now - previous
            longest = max(longest, gap)
            if gap > .milliseconds(12) { hitches += 1 }
            previous = now
        }
        return (milliseconds(longest), hitches)
    }

    static func waitForProfiler() async {
        let attachDelay = UserDefaults.standard.double(forKey: "snapshotPerfAttachDelay")
        if attachDelay > 0 {
            print("perf waiting \(attachDelay) s for a profiler to attach to pid \(ProcessInfo.processInfo.processIdentifier)")
            try? await Task.sleep(for: .seconds(attachDelay))
        }
        if UserDefaults.standard.string(forKey: "snapshotPerfSample") != nil { berth_sampler_begin() }
    }

    private static func scrollPerformance(window: NSWindow, conversation: Bool = false, step name: String? = nil) async {
        flushDisplay(window)
        await waitForProfiler()
        guard let scroll = tallestScrollView(in: window) else {
            if conversation { conversationPerfFailure("could not find the transcript scroll view") }
            return
        }

        let clip = scroll.contentView
        let cpuStart = cpuMilliseconds()
        let mainStart = mainThreadMilliseconds()
        let wallStart = ContinuousClock.now
        var times: [Double] = []
        var mainTimes: [Double] = []
        _ = PerfCounters.drain()
        for step in 0...80 {
            guard let ends = scrollEndpoints(scroll) else { break }

            let fraction = Double(abs(40 - step)) / 40
            let start = ContinuousClock.now
            let stepMainStart = mainThreadMilliseconds()
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: ends.top + (ends.bottom - ends.top) * fraction))
            scroll.reflectScrolledClipView(clip)
            flushDisplay(window)
            times.append(milliseconds(ContinuousClock.now - start))
            mainTimes.append(mainThreadMilliseconds() - stepMainStart)
            if conversation { try? await Task.sleep(for: .milliseconds(5)) } else { await Task.yield() }
            if conversation, step == 40 || step == 80 {
                _ = await waitForConversationDisplay(window: window, label: "scroll endpoint \(step)") {
                    guard let ends = scrollEndpoints(scroll) else { return false }

                    let target = step == 40 ? ends.top : ends.bottom
                    if abs(clip.bounds.minY - target) <= 2 { return true }

                    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
                    scroll.reflectScrolledClipView(clip)
                    return false
                }
            }
        }
        guard !times.isEmpty else { return }

        let label = "\(conversation ? "conversation " : "")scroll bottom to top and back"
        reportPerformance(label, times, cpuMilliseconds() - cpuStart)
        reportPerfRow(name ?? (conversation ? "conversation scroll" : "sidebar scroll"), wall: times, main: mainTimes, counts: [PerfCounters.drain()], actions: times.count)
        if let slowest = times.max(), let step = times.firstIndex(of: slowest) { print("perf \(label): slowest step \(step) of \(times.count)") }
        if conversation {
            print("perf conversation scroll sweep: wall \(String(format: "%.1f", milliseconds(ContinuousClock.now - wallStart))) ms, main thread CPU \(String(format: "%.1f", mainThreadMilliseconds() - mainStart)) ms (includes work between steps)")
        }
    }

    @MainActor
    static func measurePerformance(window: NSWindow, store: Store, requestedSteps: [Substring]? = nil) async {
        let rounds = max(UserDefaults.standard.integer(forKey: "snapshotPerfRounds"), 1)
        let height = window.contentLayoutRect.height
        let startWidth = Double(window.contentLayoutRect.width)
        let steps = requestedSteps ?? (UserDefaults.standard.string(forKey: "snapshotPerfSteps") ?? "resize,sidebar,panel").split(separator: ",")
        let sidebarSplit = window.contentView.flatMap(sidebarSplitController)
        let conversationTabID = store.selectedTabID

        func timed(_ action: () -> Void) -> Double {
            let start = ContinuousClock.now
            action()
            flushDisplay(window)
            return milliseconds(ContinuousClock.now - start)
        }
        func sweep(_ label: String, _ widths: [Double]) async {
            try? await Task.sleep(for: .milliseconds(150))
            let cpuStart = cpuMilliseconds()
            var times: [Double] = []
            for width in widths {
                times.append(timed { window.setContentSize(NSSize(width: width, height: height)) })
                await Task.yield()
            }
            try? await Task.sleep(for: .milliseconds(150))
            reportPerformance(label, times, cpuMilliseconds() - cpuStart)
        }
        func toggle(_ label: String, _ count: Int, prepare: (Int) async -> Void = { _ in }, check: (() -> String?)? = nil, _ action: (Int) -> Void) async {
            let cpuStart = cpuMilliseconds()
            var times: [Double] = []
            var mainTimes: [Double] = []
            var stalls: [Double] = []
            var hitches = 0
            var counts: [(bodies: [String: Int], notifications: [String: Int])] = []
            var toolbarChanges = 0
            var failures = 0
            let frameChanges = SurfaceFrameChanges()
            let observers = store.tabs.compactMap { tab in
                tab.terminal.attachedPlatformView.map { view in
                    NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { _ in
                        MainActor.assumeIsolated { if tab.terminal.isSurfaceVisible { frameChanges.shown += 1 } else { frameChanges.hidden += 1 } }
                    }
                }
            }
            defer { observers.forEach(NotificationCenter.default.removeObserver) }
            if UserDefaults.standard.string(forKey: "snapshotPerfSample") != nil { berth_sampler_begin() }
            for index in 0..<count {
                await prepare(index)
                let toolbarBefore = window.toolbar?.items.map(\.itemIdentifier)
                _ = PerfCounters.drain()
                let mainStart = mainThreadMilliseconds()
                let time = timed { action(index) }
                let sampleStart = ContinuousClock.now
                let sampler = Task { await sampleHitches(from: sampleStart) }
                try? await Task.sleep(for: .milliseconds(600))
                let mainTime = mainThreadMilliseconds() - mainStart
                counts.append(PerfCounters.drain())
                let sample = await sampler.value
                times.append(time)
                mainTimes.append(mainTime)
                stalls.append(sample.longest)
                hitches += sample.hitches
                if window.toolbar?.items.map(\.itemIdentifier) != toolbarBefore { toolbarChanges += 1 }
                if let problem = check?() {
                    failures += 1
                    print("perf FAIL \(label) step \(index): \(problem)")
                }
            }
            print("perf \(label) toolbar item set changed on \(toolbarChanges) of \(count) steps\(check == nil ? "" : ", shown tab check failed on \(failures)")")
            reportPerformance(label, times, cpuMilliseconds() - cpuStart)
            reportPerfRow(label.components(separatedBy: " (")[0], wall: times, main: mainTimes, stall: stalls, counts: counts)
            let selectedFrame = store.tabs.first(where: \.terminal.isSurfaceVisible)?.terminal.attachedPlatformView?.frame
            let selectedSurface = selectedFrame.map { "\(Int($0.width))x\(Int($0.height))" } ?? "none"
            print("perf \(label) per toggle: main thread CPU \(mainTimes.map { String(format: "%.0f", $0) }.joined(separator: " ")) ms, longest stall \(stalls.map { String(format: "%.0f", $0) }.joined(separator: " ")) ms")
            mainTimes.sort()
            stalls.sort()
            print("perf \(label) settled: main thread CPU median \(String(format: "%.1f", mainTimes[count / 2])) ms, longest stall median \(String(format: "%.1f", stalls[count / 2])) ms, hitches >12 ms total \(hitches), surface frame changes hidden \(frameChanges.hidden) shown \(frameChanges.shown), selected surface \(selectedSurface)")
        }
        if requestedSteps == nil { await runPerfSetup(store: store, window: window) }

        if !steps.contains("scroll") { await waitForProfiler() }
        if steps.contains("resize") {
            let wide = Array(stride(from: startWidth, through: 900, by: -(startWidth - 900) / 24))
            await sweep("resize \(Int(startWidth)) to 900 (live resize steps, 25 widths)", wide)
            await sweep("resize 900 to \(Int(startWidth)) (25 widths)", wide.reversed())
            await sweep("resize across the 801 pt sidebar yield (1100 to 1000 in 2 pt steps)", Array(stride(from: 1100.0, through: 1000, by: -2)))
            window.setContentSize(NSSize(width: startWidth, height: height))
        }
        if steps.contains("scroll") { await scrollPerformance(window: window) }
        for step in ["refresh", "live"] where steps.contains(Substring(step)) {
            flushDisplay(window)
            try? await Task.sleep(for: .milliseconds(300))
            let ticks = rounds * 10
            var costs: [Double] = []
            for _ in 0..<ticks {
                let mainStart = mainThreadMilliseconds()
                if step == "refresh" { store.refresh(); await store.waitForScan() } else { store.refreshLive() }
                try? await Task.sleep(for: .milliseconds(100))
                costs.append(mainThreadMilliseconds() - mainStart)
            }
            costs.sort()
            print("perf store \(step): \(ticks) ticks, main thread CPU per tick median \(String(format: "%.2f", costs[ticks / 2])) ms, min \(String(format: "%.2f", costs[0])) ms")
        }
        if steps.contains("layout") {
            let calls = rounds * 10
            var start = mainThreadMilliseconds()
            for _ in 0..<calls { _ = store.sidebarLayout }
            let layout = (mainThreadMilliseconds() - start) / Double(calls)
            start = mainThreadMilliseconds()
            for _ in 0..<calls { _ = store.sidebarOrderedTabs }
            let ordered = (mainThreadMilliseconds() - start) / Double(calls)
            print("perf store layout: \(calls) calls, sidebarLayout \(String(format: "%.2f", layout)) ms, sidebarOrderedTabs \(String(format: "%.2f", ordered)) ms")
        }
        if steps.contains("rows") {
            let passes = rounds * 5
            let sessions = store.sessionsByID.values.sorted { $0.id < $1.id }
            var work = 0
            let start = mainThreadMilliseconds()
            for _ in 0..<passes {
                for session in sessions {
                    work &+= rowStoreWork(store: store, session: session)
                }
            }
            let perPass = (mainThreadMilliseconds() - start) / Double(passes)
            let perRow = sessions.isEmpty ? 0 : perPass / Double(sessions.count)
            precondition(work >= 0)
            print("perf store rows: \(passes) passes over \(sessions.count) sessions, \(String(format: "%.2f", perPass)) ms per pass, \(String(format: "%.3f", perRow)) ms per row")
        }
        if steps.contains("termstream") { await startTerminalStream(store: store) }
        if steps.contains("idle") {
            await toggle("idle (no action)", rounds * 2) { _ in }
        }
        if steps.contains("launcher") { await measureLauncher(store: store, window: window, rounds: rounds) }
        if steps.contains("palette") { await measurePalette(store: store, window: window, rounds: rounds) }
        if steps.contains("resize3") { await measureResize(window: window) }
        if steps.contains("diffopen") || steps.contains("diffscroll") { await measureReviewDiff(store: store, window: window, rounds: rounds, steps: steps) }
        if steps.contains("wakeups") { await measureWakeups("idle 20 s with \(store.tabs.count) tabs open", seconds: max(UserDefaults.standard.integer(forKey: "snapshotPerfIdleSeconds"), 20)) }
        if steps.contains("panes") { await measurePaneModes(store: store, window: window, rounds: rounds) }
        if steps.contains("flip") { await measureStatusFlip(store: store, window: window, rounds: rounds) }
        if steps.contains("sidebar") {
            try? await Task.sleep(for: .milliseconds(150))
            await toggle("toggle session sidebar (\(rounds * 2) toggles)", rounds * 2) { _ in sidebarSplit?.toggleSidebar(nil) }
        }
        if steps.contains("panel") {
            try? await Task.sleep(for: .milliseconds(150))
            await toggle("toggle Review panel (\(rounds * 2) toggles)", rounds * 2) { _ in
                (AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges).perform(on: store)
            }
        }
        if steps.contains("dividerdrag") { await measureDividerDrag(window: window) }
        if steps.contains("dividersteps") { await measureDividerSteps(store: store, window: window, rounds: rounds) }
        if steps.contains("togglefps") { await measureToggleFrames(store: store, window: window, rounds: rounds) }
        if steps.contains("keys") { await probeItemKeys(store: store, window: window) }
        if steps.contains("segments") {
            try? await Task.sleep(for: .milliseconds(150))
            let order = (UserDefaults.standard.string(forKey: "snapshotPerfSegments") ?? "terminals,issues,prs,sessions").split(separator: ",").map { $0 == "prs" ? SidebarSegment.pullRequests : SidebarSegment(rawValue: String($0)) ?? .sessions }
            await toggle("switch sidebar segment", rounds * 8) { store.sidebarSegment = order[$0 % order.count] }
            store.sidebarSegment = .pullRequests
            let scopes = ItemListScope.pullRequests
            await toggle("open pull request list", rounds * 8) { store.itemLists.show(scopes[$0 % scopes.count]) }
            store.sidebarSegment = .sessions
        }
        if steps.contains("tabs"), let model = store.reviewModel, let home = model.tabs.first(where: { $0.document.compare == .uncommitted }) {
            try? await Task.sleep(for: .seconds(1))
            for tab in model.tabs where tab.id != home.id {
                let document = tab.document
                let label = document.agent.map { _ in "agent" } ?? (document.issue != nil ? "issue" : document.pullRequestTab == .details ? "pull request" : document.compare?.isHistorical == true ? "commit" : "file")
                var times: [Double] = []
                var mainTimes: [Double] = []
                var counts: [(bodies: [String: Int], notifications: [String: Int])] = []
                let cpuStart = cpuMilliseconds()
                for _ in 0..<rounds * 8 {
                    model.showTab(home.id)
                    flushDisplay(window)
                    await Task.yield()
                    _ = PerfCounters.drain()
                    let mainStart = mainThreadMilliseconds()
                    times.append(timed { model.showTab(tab.id) })
                    mainTimes.append(mainThreadMilliseconds() - mainStart)
                    counts.append(PerfCounters.drain())
                }
                reportPerformance("switch document tab to \(label)", times, cpuMilliseconds() - cpuStart)
                reportPerfRow("switch document tab to \(label)", wall: times, main: mainTimes, counts: counts)
            }
        }
        if steps.contains("strip"), let model = store.reviewModel {
            try? await Task.sleep(for: .seconds(1))
            let files = (UserDefaults.standard.string(forKey: "snapshotTabStripFiles") ?? (4...9).map { String(format: "ledger-%02d.txt", $0) }.joined(separator: "|")).split(separator: "|").map(String.init)
            await toggle("tab strip open", files.count) { index in
                model.open(model.workingDocument(files[index]))
                if let id = model.selectedTabID { model.keep(id) }
            }
            await toggle("tab strip select", rounds * 8) { index in model.showTab(model.tabs[index % model.tabs.count].id) }
            await toggle("tab strip reorder", rounds * 8) { _ in model.moveTab(model.tabs[0].id, to: model.tabs.count - 1) }
            for round in 0..<rounds * 4 {
                guard let first = model.tabs.first, let second = model.tabs.dropFirst().first else { break }

                let title = (first.document.path as NSString).lastPathComponent
                let distance = (Self.tabFrames[(second.document.path as NSString).lastPathComponent]?.width ?? 80) * 1.2
                model.showTab(first.id)
                try? await Task.sleep(for: .milliseconds(800))
                _ = PerfCounters.drain()
                let mainStart = mainThreadMilliseconds()
                let start = ContinuousClock.now
                let sampler = Task { await sampleHitches(from: start, for: .milliseconds(1500)) }
                let dragged = await dragDocumentTab(title, by: distance, steps: 20, in: window)
                try? await Task.sleep(for: .milliseconds(900))
                let sample = await sampler.value
                let bodies = PerfCounters.drain().bodies.filter { $0.key.contains("Tab") || $0.key.contains("DocumentStrip") }.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
                print("perf tab strip drag \(round): \(dragged ? "dragged" : "no tab frame"), \(model.tabs.firstIndex { $0.id == first.id } == 1 ? "moved" : "not moved"), main thread CPU \(String(format: "%.1f", mainThreadMilliseconds() - mainStart)) ms over \(Int(milliseconds(ContinuousClock.now - start))) ms, longest stall \(String(format: "%.1f", sample.longest)) ms, hitches >12 ms \(sample.hitches), bodies \(bodies)")
            }
            await toggle("tab strip close", files.count) { _ in
                if let id = model.tabs.last?.id { store.closeDiff(tab: id) }
            }
        }
        if steps.contains("select") {
            if !(UserDefaults.standard.string(forKey: "snapshotPerfSetup") ?? "").contains("openTabs") { openPerfTabs(store: store, count: 6) }
            try? await Task.sleep(for: .seconds(1))
            let selections = [
                ("select tab", store.tabs.map { SidebarItem.tab($0.id) }),
                ("select session row", store.tabs.compactMap(\.sessionID).map(SidebarItem.session)),
            ]
            for (label, items) in selections where !items.isEmpty {
                await toggle(label, rounds * 12, check: { shownTabProblem(store: store, window: window) }, { store.activate(items[$0 % items.count]) })
            }
            if !store.tabs.contains(where: { $0.kind == .shell && $0.parentTabID == nil }) { store.openShell(cwd: FileManager.default.homeDirectoryForCurrentUser.path) }
            if let shell = store.tabs.first(where: { $0.kind == .shell && $0.parentTabID == nil }), let conversationTabID {
                let showShell = { (_: Int) async in
                    store.activate(.tab(shell.id))
                    flushDisplay(window)
                    try? await Task.sleep(for: .milliseconds(400))
                }
                await toggle("toggle conversation", rounds * 4, check: { shownTabProblem(store: store, window: window) }, { _ in
                    guard let main = store.mainTabID else { return }

                    if store.conversationTabIDs.contains(main) { store.conversationTabIDs.remove(main) } else { store.conversationTabIDs.insert(main) }
                })
                await toggle("switch shell to Claude tab", rounds * 12, prepare: showShell, check: { shownTabProblem(store: store, window: window) }, { _ in store.activate(.tab(conversationTabID)) })
            }
        }
        if steps.contains("recent"), let conversationTabID {
            let ids = await [conversationTabID] + openPerfConversationTabs(store: store, count: 3)
            for id in ids {
                store.activate(.tab(id))
                try? await Task.sleep(for: .seconds(1))
            }
            await toggle("select recent conversation tab", rounds * 12, check: { shownTabProblem(store: store, window: window) }, { store.activate(.tab(ids[$0 % ids.count])) })
            store.isHarborShown = true
            try? await Task.sleep(for: .seconds(1))
            print("perf harbor over a focused conversation, hidden first responder \(hiddenResponder(in: window).map { "\($0) FAIL" } ?? "none PASS")")
            store.isHarborShown = false
            try? await Task.sleep(for: .seconds(1))
            let memory = memory()
            print("perf memory with \(ids.count) conversation tabs visited: footprint \(memory.footprint / 1_048_576) MB, resident \(memory.resident / 1_048_576) MB")
            await measureIdle(window: window, label: "idle after visiting \(ids.count) conversation tabs", seconds: 20)
        }
    }

    // The main tab shows exactly one of its terminal surface or its conversation, and no other tab shows either (#898).
    static func shownTabProblem(store: Store, window: NSWindow) -> String? {
        let views = sequence(first: [window.contentView].compactMap(\.self)) { level in
            let next = level.flatMap(\.subviews)
            return next.isEmpty ? nil : next
        }.joined()
        let composers = views.count { view in view is ComposerTextView && sequence(first: view, next: \.superview).allSatisfy { $0.alphaValue > 0 } }
        let surfaces = store.tabs.filter { $0.parentTabID == nil && $0.terminal.isSurfaceVisible }.map(\.id)
        let shownConversations = store.tabPresentations.filter(\.value.showsConversation).map(\.key)
        let showsOne = (composers == 1 && surfaces.isEmpty && shownConversations == [store.mainTabID]) || (composers == 0 && surfaces == [store.mainTabID] && shownConversations.isEmpty)
        let responder = hiddenResponder(in: window)
        guard !showsOne || responder != nil else { return nil }

        return "main tab \(store.mainTabID?.uuidString ?? "none") has \(composers) visible composers, shown conversations \(shownConversations.map { $0 == store.mainTabID ? "main" : "other" }), visible surfaces \(surfaces.map { $0 == store.mainTabID ? "main" : "other" }), hidden first responder \(responder ?? "none")"
    }

    static func hiddenResponder(in window: NSWindow) -> String? {
        guard let view = window.firstResponder as? NSView, sequence(first: view, next: \.superview).contains(where: { $0.alphaValue == 0 }) else { return nil }

        return String(describing: type(of: view))
    }

    static func runPerfSetup(store: Store, window: NSWindow) async {
        if !UserDefaults.standard.bool(forKey: "snapshotPerfNoTrace") { PerfCounters.observe(store, properties: storeProperties) }
        let sidebarSplit = window.contentView.flatMap(sidebarSplitController)
        print("perf setup: sidebar split controller \(sidebarSplit == nil ? "not found" : "found")")
        for step in (UserDefaults.standard.string(forKey: "snapshotPerfSetup") ?? "").split(separator: ",") {
            if step == "closeDiff" { store.closeDiff() }
            if step == "hidePanel" { AppAction.hideChanges.perform(on: store) }
            if step == "hideSessions" { sidebarSplit?.toggleSidebar(nil) }
            if step == "openTabs" {
                let defaults = UserDefaults.standard
                openPerfTabs(store: store, count: defaults.object(forKey: "snapshotPerfTabs") == nil ? 6 : defaults.integer(forKey: "snapshotPerfTabs"))
            }
            try? await Task.sleep(for: .seconds(1))
        }
        print("perf setup: \(store.tabs.count) tabs open")
    }

    static func openPerfTabs(store: Store, count: Int) {
        let sessions = store.groups.flatMap(\.sessions).filter { store.tab(forSession: $0.id) == nil }.prefix(max(count, 0))
        for session in sessions {
            let id = UUID()
            store.openShell(cwd: session.cwd, id: id)
            store.tabs.replaceAll(store.tabs.map { $0.id == id ? Tab(id: id, kind: .claude, cwd: session.cwd, sessionID: session.id, agent: session.agent, terminal: $0.terminal) : $0 })
            if store.liveBySession[session.id] == nil {
                store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: session.id, cwd: session.cwd, status: "idle"))
            }
        }
        store.refreshLive()
    }

    private static func rowStoreWork(store: Store, session: SessionSummary) -> Int {
        let id = session.id
        guard let session = store.sessionsByID[id] else { return 0 }

        let tab = store.tab(forSession: id)
        let pullRequests = store.pullRequests(of: session)
        let watch = store.pullRequestWatch(for: id, pullRequests: pullRequests)
        let task = store.task(containing: id)
        let heading = task.flatMap { store.sessionTasksByID[$0.id] }
        let members = heading?.sessions ?? []
        let hasPullRequest = !pullRequests.isEmpty
        let detail = TaskRowDetail(
            session: session,
            peers: members.count > 1 ? members : [],
            repositoryRoots: store.repositoryRoots,
            hasPullRequest: hasPullRequest,
            taskTitle: nil,
            isInNeedsAttention: false
        )
        let showsPullRequest = !hasPullRequest || task.flatMap { store.sharedSidebarPullRequests[$0.id] } == nil
        let morePullRequests = max(store.currentPullRequests(of: session, in: task, pullRequests: pullRequests).count - 1, 0)
        let issue = store.singleSessionTasksBySessionID[id]?.issue
        let detailCount = (detail.repository == nil ? 0 : 1) + (detail.agent == nil ? 0 : 1) + (detail.branch == nil ? 0 : 1)
        return pullRequests.count + morePullRequests + detailCount
            + (tab == nil ? 0 : 1) + (watch == nil ? 0 : 1) + (issue == nil ? 0 : 1) + (showsPullRequest ? 1 : 0)
    }

    private static let conversationSignposter = OSSignposter(subsystem: "com.berth.snapshot", category: "Conversation Performance")

    static func waitForConversation(_ label: String, until ready: () -> Bool) async -> ContinuousClock.Instant {
        let deadline = ContinuousClock.now + .seconds(30)
        while !ready() {
            guard ContinuousClock.now < deadline else { conversationPerfFailure("timed out waiting for \(label)") }

            try? await Task.sleep(for: .milliseconds(5))
        }
        return .now
    }

    static func waitForConversationDisplay(window: NSWindow, label: String, until ready: () -> Bool) async -> ContinuousClock.Instant {
        try? await Task.sleep(for: .milliseconds(5))
        return await waitForConversation(label) {
            flushDisplay(window)
            return ready()
        }
    }

    @discardableResult
    private static func reportConversation(_ label: String, start: ContinuousClock.Instant, model: ContinuousClock.Instant, display: ContinuousClock.Instant, mainStart: Double) -> (wall: Double, main: Double) {
        let wall = milliseconds(display - start)
        let modelWall = milliseconds(model - start)
        let main = mainThreadMilliseconds() - mainStart
        print("perf conversation \(label) phases: \(ConversationPerfCounters.drain())")
        print("perf conversation \(label): wall \(String(format: "%.1f", wall)) ms, model \(String(format: "%.1f", modelWall)) ms, main thread CPU \(String(format: "%.1f", main)) ms")
        return (wall, main)
    }

    static func measureConversationPerformance(store: Store, tab: Tab, window: NSWindow, canStream: Bool) async {
        let defaults = UserDefaults.standard
        let defaultSteps = heavyConversationTurns > 0 ? "switch,stream,scroll" : "resize,sidebar,panel"
        let steps = (defaults.string(forKey: "snapshotPerfSteps") ?? defaultSteps).split(separator: ",")
        let rounds = steps.contains("switch") ? max(defaults.integer(forKey: "snapshotPerfRounds"), 1) : 0
        await runPerfSetup(store: store, window: window)
        _ = store.activate(.tab(tab.id))
        var coldOpen = (wall: 0.0, main: 0.0)
        for index in 0...rounds {
            if index > 0 {
                AppAction.showTerminal.perform(on: store)
                _ = await waitForConversationDisplay(window: window, label: "terminal") {
                    tab.terminal.isSurfaceVisible && store.conversationModels[tab.id] == nil
                }
            }
            let label = index == 0 ? "switch cold" : "switch reopen \(index)"
            let interval = conversationSignposter.beginInterval("Show Conversation", id: conversationSignposter.makeSignpostID(), "\(label)")
            let mainStart = mainThreadMilliseconds()
            let start = ContinuousClock.now
            AppAction.showConversation.perform(on: store)
            let model = await waitForConversation("loaded turns") {
                guard let model = store.conversationModels[tab.id] else { return false }

                return model.hasLoaded && !model.turns.isEmpty
            }
            let display = await waitForConversationDisplay(window: window, label: "conversation visible at bottom") {
                guard store.selectedConversationIsVisible, !tab.terminal.isSurfaceVisible,
                      let scroll = tallestScrollView(in: window), let ends = scrollEndpoints(scroll) else { return false }

                let hasScrollableHistory = abs(ends.top - ends.bottom) > 2
                return (heavyConversationTurns == 0 || hasScrollableHistory) && abs(scroll.contentView.bounds.minY - ends.bottom) <= 2
            }
            conversationSignposter.endInterval("Show Conversation", interval)
            let opened = reportConversation(label, start: start, model: model, display: display, mainStart: mainStart)
            if index == 0 { coldOpen = opened }
        }

        guard let model = store.conversationModels[tab.id] else { conversationPerfFailure("conversation model is missing") }

        let images = model.turns.reduce(0) { $0 + ($1.prompt?.images?.count ?? 0) }
        print("perf conversation loaded: \(model.turns.count) turns, \(model.entryCount) entries, \(images) prompt images")
        let streamCount = defaults.integer(forKey: "snapshotPerfStreaming")
        let streams = streamCount > 0 ? startPerfStreams(store: store, model: canStream ? model : nil, count: streamCount) : []
        defer { streams.forEach { $0.cancel() } }
        if steps.contains("stream") {
            guard canStream else { conversationPerfFailure("stream requires the Claude conversation fixture") }

            do { try await measureConversationStream(model: model, window: window) } catch { conversationPerfFailure("stream fixture: \(error)") }
        }
        if steps.contains("mode") {
            guard canStream, let sessionID = tab.sessionID else { conversationPerfFailure("mode requires the Claude conversation fixture") }

            do { try await measureModeChip(store: store, sessionID: sessionID, model: model) } catch { conversationPerfFailure("mode fixture: \(error)") }
        }
        if steps.contains("scroll") { await scrollPerformance(window: window, conversation: true) }
        if steps.contains("livescroll") {
            guard canStream, let live = try? startTranscriptStreaming(model: model, interval: .milliseconds(250)) else { conversationPerfFailure("livescroll requires the Claude conversation fixture") }

            await scrollPerformance(window: window, step: "live conversation scroll while streaming")
            live.cancel()
        }
        if steps.contains("render") { await measureConversationRender(store: store, model: model, window: window, open: coldOpen) }
        if steps.contains("idle60") { await measureIdle(window: window, label: "idle with streaming sessions", seconds: max(defaults.integer(forKey: "snapshotPerfIdleSeconds"), 1)) }
        let conversationSteps: Set<Substring> = ["switch", "stream", "mode", "typing", "keylatency", "scroll", "livescroll", "idle60", "render"]
        let otherSteps = steps.filter { !conversationSteps.contains($0) }
        if !otherSteps.isEmpty { await measurePerformance(window: window, store: store, requestedSteps: otherSteps) }
        if steps.contains("typing") {
            _ = store.activate(.tab(tab.id))
            if !store.selectedShowsConversation { AppAction.showConversation.perform(on: store) }
            try? await Task.sleep(for: .seconds(1))
            await measureComposerTyping(window: window, store: store, tab: tab)
        }
        if steps.contains("keylatency") {
            _ = store.activate(.tab(tab.id))
            if !store.selectedShowsConversation { AppAction.showConversation.perform(on: store) }
            try? await Task.sleep(for: .seconds(1))
            await measureKeyLatency(window: window, store: store, tab: tab)
        }
    }

    private static func composer(in view: NSView) -> NSTextView? {
        guard view.alphaValue > 0 else { return nil }

        if let found = view as? ComposerTextView { return found }

        for subview in view.subviews {
            if let found = composer(in: subview) { return found }
        }
        return nil
    }

    private static func composerReplaced(_ store: Store, _ tab: Tab, _ composer: NSView?) -> String {
        let model = store.conversationModels[tab.id].map { "\(ObjectIdentifier($0))" } ?? "none"
        return "perf composer replaced: now \(composer.map { "\(ObjectIdentifier($0))" } ?? "none"), shows conversation \(store.selectedShowsConversation), suspended \(store.conversationSuspended.contains(tab.id)), model \(model), selected \(store.selectedTabID == tab.id)"
    }

    private static func bareTextView(width: CGFloat) -> NSTextView {
        let bare = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSTextView.scrollableTextView()
        bare.contentView = scroll
        bare.orderFront(nil)
        guard let textView = scroll.documentView as? NSTextView else { conversationPerfFailure("no bare text view") }

        return textView
    }

    private static func measureComposerTyping(window composerWindow: NSWindow, store: Store, tab: Tab) async {
        guard let content = composerWindow.contentView, let textView = composer(in: content) else { conversationPerfFailure("could not find the composer") }

        let bare = UserDefaults.standard.bool(forKey: "snapshotPerfTypingBare") ? bareTextView(width: textView.frame.width) : nil
        let flushes = UserDefaults.standard.string(forKey: "snapshotPerfTypingFlush") != "NO"
        let window = bare?.window ?? composerWindow
        let current = { bare ?? composer(in: content) }
        window.makeFirstResponder(bare ?? textView)
        flushDisplay(window)
        await waitForProfiler()
        print("perf typing target: composer \(textView.frame.size), hidden \(textView.isHiddenOrHasHiddenAncestor), first responder \(window.firstResponder === textView), delegate \(textView.delegate.map { String(describing: type(of: $0)) } ?? "none")")
        _ = PerfCounters.drain()
        var times: [Double] = []
        var mainTimes: [Double] = []
        var previousStart: Double?
        forceKeyWindow(window)
        var target: NSTextView = bare ?? textView
        var replaced = 0
        var refocused = 0
        let codes: [Character: UInt16] = ["c": 8, "h": 4, "e": 14, "k": 40, "t": 17, "l": 37, "d": 2, "g": 5, "r": 15, "x": 7, "p": 35, "o": 31, ".": 47, " ": 49]
        for character in String(repeating: "check the ledger export. ", count: 3) {
            guard let code = codes[character],
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: String(character), charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: code)
            else { conversationPerfFailure("no key event for \(character)") }

            if let current = current(), current !== target {
                print(composerReplaced(store, tab, current))
                target = current
                replaced += 1
            }
            if window.firstResponder !== target {
                window.makeFirstResponder(target)
                refocused += 1
            }
            let mainStart = mainThreadMilliseconds()
            if let previousStart { mainTimes.append(mainStart - previousStart) }
            previousStart = mainStart
            let start = ContinuousClock.now
            window.sendEvent(event)
            if flushes { flushDisplay(window) }
            times.append(milliseconds(ContinuousClock.now - start))
            try? await Task.sleep(for: .milliseconds(20))
        }
        mainTimes.append(mainThreadMilliseconds() - (previousStart ?? 0))
        let storedBeforeSettle = store.composerDraft(for: tab.id).value.text.count
        try? await Task.sleep(for: .milliseconds(500))
        let counts = PerfCounters.drain()
        print("perf typing result: composer view replaced \(replaced) times and refocused \(refocused) times, composer \((current() ?? target).string.count) characters, Store draft \(storedBeforeSettle) characters after typing and \(store.composerDraft(for: tab.id).value.text.count) after 500 ms")
        let typed = (current() ?? target).string.count
        guard typed >= times.count else { conversationPerfFailure("the composer took \(typed) of \(times.count) characters") }

        let delay = UserDefaults.standard.string(forKey: "snapshotComposerEchoDelay")
        let variant = [bare == nil ? nil : "into a bare NSTextView", flushes ? nil : "without the forced flush", delay.map { "with the Store echo delayed \($0) ms" }].compactMap(\.self)
        reportPerfRow((["typing"] + variant).joined(separator: " "), wall: times, main: mainTimes, counts: [counts], actions: times.count)
    }

    private static func measureKeyLatency(window: NSWindow, store: Store, tab: Tab) async {
        guard let content = window.contentView, let textView = composer(in: content) else { conversationPerfFailure("could not find the composer") }

        let requested = UserDefaults.standard.integer(forKey: "snapshotPerfKeyCount")
        let count = requested > 0 ? requested : 250
        let interval = 0.04
        forceKeyWindow(window)
        window.makeFirstResponder(textView)
        flushDisplay(window)
        await waitForProfiler()
        let start = ProcessInfo.processInfo.systemUptime + 0.2
        let text = Array(String(repeating: "check the ledger export ", count: count / 24 + 1).prefix(count))
        let codes: [Character: UInt16] = ["c": 8, "h": 4, "e": 14, "k": 40, "t": 17, "l": 37, "d": 2, "g": 5, "r": 15, "x": 7, "p": 35, "o": 31, " ": 49]
        let events = text.enumerated().compactMap { index, character in
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: start + Double(index) * interval, windowNumber: window.windowNumber, context: nil, characters: String(character), charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: codes[character] ?? 49)
        }
        let latencies = KeyLatencies()
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.windowNumber == window.windowNumber else { return event }

            latencies.awaiting.append(event.timestamp)
            window.sendEvent(event)
            return nil
        }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in
            MainActor.assumeIsolated { latencies.commit() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        _ = PerfCounters.drain()
        let mainStart = mainThreadMilliseconds()
        nonisolated(unsafe) let posted = events
        let app = NSApp
        typealias Post = @convention(c) (AnyObject, Selector, NSEvent, ObjCBool) -> Void
        let selector = #selector(NSApplication.postEvent(_:atStart:))
        let post = unsafeBitCast(class_getMethodImplementation(NSApplication.self, selector), to: Post.self)
        let queue = DispatchQueue(label: "perf keystrokes", qos: .userInteractive)
        let now = ProcessInfo.processInfo.systemUptime
        for index in posted.indices {
            queue.asyncAfter(deadline: .now() + (posted[index].timestamp - now)) {
                if let app { post(app, selector, posted[index], false) }
            }
        }
        let deadline = ContinuousClock.now + .seconds(Double(events.count) * interval + 10)
        var shown: NSView? = textView
        var replaced = 0
        while latencies.values.count < events.count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
            let now = composer(in: content)
            if now !== shown {
                print(composerReplaced(store, tab, now))
                shown = now
                replaced += 1
            }
        }
        let main = mainThreadMilliseconds() - mainStart
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        if let monitor { NSEvent.removeMonitor(monitor) }
        let counts = PerfCounters.drain()
        let typed = (composer(in: content) ?? textView).string.count
        print("perf keystroke latency: \(latencies.values.count) of \(events.count) keys committed, composer \(typed) characters, every \(Int(interval * 1000)) ms, composer view replaced \(replaced) times")
        guard latencies.values.count == events.count, typed >= events.count else { conversationPerfFailure("only \(latencies.values.count) of \(events.count) keystrokes committed and \(typed) reached the composer") }

        reportPerfRow("keystroke to commit latency, key every \(Int(interval * 1000)) ms", wall: latencies.values, main: [main / Double(events.count)], counts: [counts], actions: events.count)
    }

    private static func measureModeChip(store _: Store, sessionID _: String, model: ConversationModel) async throws {
        let transcript = conversationTranscript.resolvingSymlinksInPath()
        guard model.permissionMode == "acceptEdits" else { conversationPerfFailure("mode requires -snapshotConversationMode acceptEdits") }

        let lagMilliseconds = max(UserDefaults.standard.integer(forKey: "snapshotPerfModeLag"), 0)
        let handle = try FileHandle(forWritingTo: transcript)
        defer { try? handle.close() }
        try handle.seekToEnd()

        let start = ContinuousClock.now
        model.cycleMode()
        let clicked = ContinuousClock.now
        let lagged = Task {
            try? await Task.sleep(for: .milliseconds(lagMilliseconds))
            try? handle.write(contentsOf: Data(#"{"type":"permission-mode","permissionMode":"plan","sessionId":"\#(conversationSession)"}"#.utf8 + [10]))
            model.refresh()
        }
        let labelled = await waitForConversation("chip label") { model.shownPermissionMode == "plan" }
        await lagged.value
        let reported = await waitForConversation("reported mode") { model.permissionMode == "plan" }
        let labelMilliseconds = milliseconds(labelled - start)
        print("perf conversation mode chip: click handler \(String(format: "%.1f", milliseconds(clicked - start))) ms, label changed \(String(format: "%.1f", labelMilliseconds)) ms after click (transcript record lagged \(lagMilliseconds) ms, reported \(String(format: "%.1f", milliseconds(reported - start))) ms), \(labelMilliseconds < 50 && model.pickedMode == nil && model.shownPermissionMode == "plan" ? "PASS" : "FAIL")")
    }

    private static func measureConversationStream(model: ConversationModel, window: NSWindow) async throws {
        let transcript = conversationTranscript.resolvingSymlinksInPath()
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              transcript.path.hasPrefix(URL(filePath: home).resolvingSymlinksInPath().path + "/.claude/projects/") else {
            conversationPerfFailure("stream requires a transcript inside the fixture home")
        }

        let handle = try FileHandle(forWritingTo: transcript)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let isWatching = model.isWatchingTranscript
        print("perf conversation stream source: \(isWatching ? "FSEvents" : "explicit refresh (FSEvents unavailable)")")

        func append(_ label: String, type: String = "assistant", block: [String: Any], matches: (Turn) -> Bool) async throws {
            let data = try conversationRecord(id: "perf-stream-\(model.entryCount)", type: type, date: .now, blocks: [block])
            let entryCount = model.entryCount
            let interval = conversationSignposter.beginInterval("Transcript Append", id: conversationSignposter.makeSignpostID(), "\(label)")
            let mainStart = mainThreadMilliseconds()
            let start = ContinuousClock.now
            try handle.write(contentsOf: data)
            model.refresh()
            let reflected = await waitForConversation(label) {
                model.entryCount == entryCount + 1 && model.turns.last.map(matches) == true
            }
            let display = await waitForConversationDisplay(window: window, label: "\(label) display") {
                tallestScrollView(in: window) != nil
            }
            conversationSignposter.endInterval("Transcript Append", interval)
            reportConversation(label, start: start, model: reflected, display: display, mainStart: mainStart)
        }

        let prompt = "Verify one more invented batch and show the export result."
        try await append("stream prompt", type: "user", block: ["type": "text", "text": prompt]) { $0.prompt?.text == prompt }
        let reply = heavyConversationReply(turn: heavyConversationTurns + 1)
        for length in [480, 1500, reply.count] {
            let text = String(reply.prefix(length))
            try await append("stream reply \(text.count) chars", block: ["type": "text", "text": text]) { turn in
                guard case let .reply(entry)? = turn.parts.last else { return false }

                return entry.text == text
            }
        }
        let toolID = "perf-stream-bash"
        let tool: [String: Any] = ["type": "tool_use", "id": toolID, "name": "Bash", "input": ["command": "swift test --filter LedgerExportTests"]]
        try await append("stream tool_use", block: tool) { $0.openCall?.use.toolID == toolID }
        let result = "Executed 12 tests, with 0 failures."
        try await append("stream tool_result", type: "user", block: ["type": "tool_result", "tool_use_id": toolID, "content": result]) { turn in
            guard case let .work(calls)? = turn.parts.last, let call = calls.last else { return false }

            return call.use.toolID == toolID && call.result?.text == result
        }
    }
}

@MainActor
private final class KeyLatencies {
    var awaiting: [TimeInterval] = []
    var values: [Double] = []

    func commit() {
        guard !awaiting.isEmpty else { return }

        let now = ProcessInfo.processInfo.systemUptime
        values += awaiting.map { (now - $0) * 1000 }
        awaiting = []
    }
}

#endif
