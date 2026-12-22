#if DEBUG
import AppKit
import BerthCore
import Foundation
import ObjectiveC

extension Snapshot {
    static var busyRepositoryCount: Int {
        let count = UserDefaults.standard.integer(forKey: "snapshotBusyRepos")
        return count > 0 ? count : 30
    }

    nonisolated(unsafe) static var perfStreamTicks: [String: Int] = [:]

    static func perfStreamed(_ sessions: [SessionSummary]?) -> [SessionSummary]? {
        guard !perfStreamTicks.isEmpty else { return sessions }

        // A real scan returns TranscriptIndex's dictionary order, which changes on every refresh.
        return sessions?.shuffled().map { session in
            guard let tick = perfStreamTicks[session.id] else { return session }

            var streamed = SessionSummary(id: session.id, cwd: session.cwd, title: session.title, lastActivity: .now, lastPrompt: session.lastPrompt, lastTypedPrompt: session.lastTypedPrompt, branch: session.branch, branches: session.branches, pullRequests: session.pullRequests, issueRefs: session.issueRefs, createdIssues: session.createdIssues, issueNumbers: session.issueNumbers, referencedPullRequests: session.referencedPullRequests, continuedIn: session.continuedIn, originalCwd: session.originalCwd, context: SessionContext(model: "fixture", tokens: 20_000 + tick * 400, window: 200_000), modelSettings: session.modelSettings, agent: session.agent, startedAt: session.startedAt, recap: session.recap, entrypoint: session.entrypoint, titleIsDerived: session.titleIsDerived, turnError: session.turnError)
            streamed.checkout = session.checkout
            return streamed
        }
    }

    static func forceKeyWindow(_ window: NSWindow) {
        let keyWindow: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        let isKey: @convention(block) (NSWindow) -> Bool = { $0 === window }
        method_setImplementation(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow))!, imp_implementationWithBlock(keyWindow))
        method_setImplementation(class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow))!, imp_implementationWithBlock(isKey))
    }

    static func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }

    static func percentile95(_ values: [Double]) -> Double {
        values.sorted()[min(values.count - 1, Int((Double(values.count) * 0.95).rounded(.down)))]
    }

    static func reportPerfRow(_ step: String, wall: [Double], main: [Double], process: Double? = nil, stall: [Double] = [], counts: [(bodies: [String: Int], notifications: [String: Int])], actions: Int? = nil, seconds: Double? = nil, extra: [String: Any] = [:]) {
        func perAction(_ rows: [[String: Int]]) -> [String: Double] {
            let totals = rows.reduce(into: [String: Int]()) { $0.merge($1, uniquingKeysWith: +) }
            return totals.mapValues { (Double($0) / Double(actions ?? rows.count) * 10).rounded() / 10 }
        }
        func top(_ values: [String: Double]) -> [String: Double] {
            Dictionary(uniqueKeysWithValues: values.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.prefix(10).map { ($0.key, $0.value) })
        }
        let bodies = perAction(counts.map(\.bodies))
        let notifications = perAction(counts.map(\.notifications))
        var row: [String: Any] = [
            "step": step, "n": wall.count,
            "wallMedianMs": median(wall), "wallP95Ms": percentile95(wall), "wallMaxMs": wall.max() ?? 0,
            "mainMedianMs": median(main), "mainMaxMs": main.max() ?? 0,
            "bodiesPerAction": bodies.values.reduce(0, +), "bodies": top(bodies),
            "notificationsPerAction": notifications.values.reduce(0, +), "notifications": top(notifications),
        ]
        if !stall.isEmpty { row["stallMedianMs"] = median(stall) }
        if let seconds { row["windowSeconds"] = seconds }
        if let process { row["processMs"] = process }
        row.merge(extra) { current, _ in current }
        let json = (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        print("perf row \(json)")
        if let path = UserDefaults.standard.string(forKey: "snapshotPerfSample") { berth_sampler_dump("\(path)-\(step.filter { $0.isLetter || $0.isNumber })-\(Int(Date.now.timeIntervalSince1970)).txt") }
    }

    @MainActor
    static func perfStep(_ step: String, window: NSWindow, repeats: Int, settle: Duration = .milliseconds(400), prepare: (Int) async -> Void = { _ in }, action: (Int) async -> Void) async {
        var wall: [Double] = []
        var main: [Double] = []
        var counts: [(bodies: [String: Int], notifications: [String: Int])] = []
        if UserDefaults.standard.string(forKey: "snapshotPerfSample") != nil { berth_sampler_begin() }
        for index in 0..<repeats {
            await prepare(index)
            _ = PerfCounters.drain()
            let mainStart = mainThreadMilliseconds()
            let start = ContinuousClock.now
            await action(index)
            flushDisplay(window)
            wall.append(milliseconds(ContinuousClock.now - start))
            try? await Task.sleep(for: settle)
            main.append(mainThreadMilliseconds() - mainStart)
            counts.append(PerfCounters.drain())
        }
        reportPerfRow(step, wall: wall, main: main, counts: counts)
    }

    @MainActor
    static func measureLauncher(store: Store, window: NSWindow, rounds: Int) async {
        forceKeyWindow(window)
        let reset = { (_: Int) async in
            store.launcherMode = nil
            window.makeFirstResponder(nil)
            try? await Task.sleep(for: .milliseconds(300))
        }
        await perfStep("launcher open to focused field", window: window, repeats: rounds * 4, prepare: reset) { _ in
            AppAction.newSession.perform(on: store)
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
    static func measurePaneModes(store: Store, window: NSWindow, rounds: Int) async {
        let panes: [SessionPane] = [.files, .tasks, .terminal, .changes]
        await perfStep("right sidebar switch mode", window: window, repeats: rounds * 8) { index in
            panes[index % panes.count].action.perform(on: store)
        }
    }

    @MainActor
    static func measureStatusFlip(store: Store, window: NSWindow, rounds: Int) async {
        let opened = Set(store.tabs.compactMap(\.sessionID))
        let sessions = store.groups.flatMap(\.sessions).filter { !opened.contains($0.id) }
        guard let session = sessions.dropFirst(sessions.count / 2).first else { conversationPerfFailure("flip needs sessions without a tab") }

        await perfStep("unrelated session status flip", window: window, repeats: rounds * 8) { index in
            let now = Date.now.timeIntervalSince1970 * 1000
            store.fakeLiveSessions.removeAll { $0.sessionId == session.id }
            store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: session.id, cwd: session.cwd, status: index.isMultiple(of: 2) ? "busy" : "idle", statusUpdatedAt: now, startedAt: now))
            store.refreshLive()
        }
        store.fakeLiveSessions.removeAll { $0.sessionId == session.id }
        store.refreshLive()
    }

    @MainActor
    static func startPerfStreams(store: Store, model: ConversationModel?, count: Int) -> [Task<Void, Never>] {
        let fixtureCount = model == nil ? count : count - 1
        let ids = store.tabs.filter { $0.id != store.selectedTabID }.compactMap(\.sessionID).prefix(fixtureCount).map(\.self)
        let sessions = Task {
            var tick = 0
            while !Task.isCancelled {
                tick += 1
                let now = Date.now.timeIntervalSince1970 * 1000
                for id in ids { perfStreamTicks[id] = tick }
                store.fakeLiveSessions.removeAll { ids.contains($0.sessionId) }
                store.fakeLiveSessions += ids.compactMap { id in
                    store.sessionsByID[id].map { LiveSession(pid: 0, sessionId: id, cwd: $0.cwd, status: "busy", statusUpdatedAt: now, startedAt: now) }
                }
                store.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        guard let model, let transcript = try? startTranscriptStreaming(model: model, interval: .seconds(1)) else { return [sessions] }

        return [sessions, transcript]
    }

    @MainActor
    static func startTranscriptStreaming(model: ConversationModel, interval: Duration) throws -> Task<Void, Never> {
        let handle = try FileHandle(forWritingTo: conversationTranscript.resolvingSymlinksInPath())
        try handle.seekToEnd()
        return Task {
            defer { try? handle.close() }
            var tick = 0
            while !Task.isCancelled {
                tick += 1
                let blocks: (String, [[String: Any]]) = switch tick % 4 {
                case 1: ("assistant", [["type": "tool_use", "id": "perf-live-\(tick)", "name": "Bash", "input": ["command": "swift test --filter LedgerTests\(tick)"]]])
                case 2: ("user", [["type": "tool_result", "tool_use_id": "perf-live-\(tick - 1)", "content": "Executed 12 tests, with 0 failures."]])
                default: ("assistant", [["type": "text", "text": "Checked batch \(tick): the export matches the settlement file."]])
                }
                if let data = try? conversationRecord(id: "perf-live-record-\(tick)", type: blocks.0, date: .now, blocks: blocks.1) {
                    try? handle.write(contentsOf: data)
                    if !model.isWatchingTranscript, Store.shared.conversationModels.values.contains(where: { $0 === model }) { model.refresh() }
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    @MainActor
    static func openPerfConversationTabs(store: Store, count: Int) async -> [Tab.ID] {
        let source = conversationTranscript.resolvingSymlinksInPath()
        guard let transcript = try? String(contentsOf: source, encoding: .utf8) else { return [] }

        let sessionIDs = (1...count).map { "perf-conversation-\($0)" }
        for sessionID in sessionIDs {
            let copy = transcript.replacing(#""sessionId":"\#(conversationSession)""#, with: #""sessionId":"\#(sessionID)""#)
            try? copy.write(to: source.deletingLastPathComponent().appending(path: "\(sessionID).jsonl"), atomically: true, encoding: .utf8)
        }
        store.refresh()
        let deadline = Date.now.addingTimeInterval(10)
        while Date.now < deadline, sessionIDs.contains(where: { store.sessionIndex(for: .claude).url(ofSession: $0) == nil }) {
            try? await Task.sleep(for: .milliseconds(100))
        }

        let now = Date.now.timeIntervalSince1970 * 1000
        let status = UserDefaults.standard.integer(forKey: "snapshotPerfStreaming") > 0 ? "busy" : "idle"
        let selected = store.selectedTabID
        let ids = sessionIDs.filter { store.sessionIndex(for: .claude).url(ofSession: $0) != nil }.map { sessionID in
            let id = UUID()
            store.openShell(cwd: conversationFolder, id: id)
            store.tabs.replaceAll(store.tabs.map { $0.id == id ? Tab(id: id, kind: .claude, cwd: conversationFolder, sessionID: sessionID, agent: .claude, terminal: $0.terminal) : $0 })
            store.conversationTabIDs.insert(id)
            store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: sessionID, cwd: conversationFolder, status: status, statusUpdatedAt: now, startedAt: now))
            return id
        }
        store.refreshLive()
        if let selected { store.activate(.tab(selected)) }
        return ids
    }

    @MainActor
    static func measureIdle(window _: NSWindow, label: String, seconds: Int) async {
        try? await Task.sleep(for: .seconds(2))
        await waitForProfiler()
        _ = PerfCounters.drain()
        let mainStart = mainThreadMilliseconds()
        let processStart = cpuMilliseconds()
        let start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(seconds))
        let main = mainThreadMilliseconds() - mainStart
        reportPerfRow(label, wall: [milliseconds(ContinuousClock.now - start)], main: [main], process: cpuMilliseconds() - processStart, counts: [PerfCounters.drain()], seconds: Double(seconds))
    }
}
#endif
