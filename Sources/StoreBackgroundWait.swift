import BerthCore
import BerthUI
import Foundation

typealias WaitActivities = [String: (activity: TranscriptActivity, recent: RecentEntries)]
private typealias WaitSource = (session: LiveSession, agent: Agent, index: any SessionIndex)

struct WaitScanState {
    var activities = WaitActivities()
    var task: Task<Void, Never>?
    var isRequested = false
}

extension Store {
    func rowState(of live: LiveSession?) -> RowState? {
        RowState(live: live, isWaitingOnTasks: live.flatMap { backgroundWaits[$0.sessionId] }.map { !$0.waitsOnAgent } ?? false)
    }

    func refreshBackgroundWaits() {
        if waitScanState.task != nil {
            waitScanState.isRequested = true
            return
        }
        let busy = liveBySession.values.compactMap { live -> WaitSource? in
            guard live.activity == .working || live.status == "waiting",
                  let agent = sessionsByID[live.sessionId]?.agent ?? (live.pid > 0 ? .claude : nil)
            else { return nil }

            return (live, agent, sessionIndex(for: agent))
        }
        guard !busy.isEmpty || !waitScanState.activities.isEmpty || !liveLines.isEmpty || machines.connections.contains(where: { !$0.progress.lines.isEmpty }) else { return }

        waitScanState.task = Task { [self] in
            let (activities, waits, lines) = await Task.detached { [cache = waitScanState.activities] in
                Self.scanBackgroundWaits(of: busy, cache: cache)
            }.value
            waitScanState.activities = activities
            let progress = machines.connections.map(\.progress)
            let shownWaits = progress.reduce(waits) { $0.merging($1.waits) { here, _ in here } }
            if backgroundWaits != shownWaits { backgroundWaits = shownWaits }
            let allLines = progress.reduce(lines) { $0.merging($1.lines) { here, _ in here } }
            #if DEBUG
            let shownLines = allLines.merging(fakeLiveLines) { _, fake in fake }
            #else
            let shownLines = allLines
            #endif
            if liveLines != shownLines { liveLines = shownLines }
            waitScanState.task = nil
            if waitScanState.isRequested {
                waitScanState.isRequested = false
                refreshBackgroundWaits()
            }
        }
    }

    private nonisolated static func scanBackgroundWaits(of sessions: [WaitSource], cache: WaitActivities) -> (WaitActivities, [String: BackgroundWait], [String: LiveLine]) {
        var activities = WaitActivities()
        var waits: [String: BackgroundWait] = [:]
        var lines: [String: LiveLine] = [:]
        for (session, agent, index) in sessions {
            guard let url = index.url(ofSession: session.sessionId) else { continue }

            let cached = cache[session.sessionId].flatMap { $0.recent.url == url ? $0 : nil }
            var recent = cached?.recent ?? RecentEntries(url: url)
            let harness = agent.harness
            lines[session.sessionId] = recent.liveLine(for: session, using: harness)
            var activity = cached?.activity ?? TranscriptActivity(keepsTaskHistory: true)
            if harness.usesTranscriptActivity, session.activity == .working {
                let pid: Int32? = session.pid > 1 ? session.pid : nil
                waits[session.sessionId] = BackgroundWait(entries: recent.entries) {
                    activity.read(url)
                    return activity.backgroundTasks(of: session, in: url, isProcessGone: { output in pid.map { ProcessAncestry.isOutputGone(output, under: $0) } ?? false })
                }
            }
            activities[session.sessionId] = (activity, recent)
        }
        return (activities, waits, lines)
    }
}
