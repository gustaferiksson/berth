import BerthCore
import BerthUI
import Foundation

typealias WaitActivities = [String: (activity: TranscriptActivity, recent: RecentEntries)]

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
        let busy = liveBySession.values.filter { live in
            guard live.activity == .working || live.status == "waiting" else { return false }

            return sessionsByID[live.sessionId]?.agent.harness.usesTranscriptActivity ?? (live.pid > 0)
        }
        guard !busy.isEmpty || !backgroundWaits.isEmpty || !liveLines.isEmpty else { return }

        waitScanState.task = Task { [self] in
            let (activities, waits, lines) = await Task.detached { [index, cache = waitScanState.activities] in
                Self.scanBackgroundWaits(of: busy, index: index, cache: cache)
            }.value
            waitScanState.activities = activities
            if backgroundWaits != waits { backgroundWaits = waits }
            #if DEBUG
            let shownLines = lines.merging(fakeLiveLines) { _, fake in fake }
            #else
            let shownLines = lines
            #endif
            if liveLines != shownLines { liveLines = shownLines }
            waitScanState.task = nil
            if waitScanState.isRequested {
                waitScanState.isRequested = false
                refreshBackgroundWaits()
            }
        }
    }

    private nonisolated static func scanBackgroundWaits(of sessions: [LiveSession], index: TranscriptIndex, cache: WaitActivities) -> (WaitActivities, [String: BackgroundWait], [String: LiveLine]) {
        var activities = WaitActivities()
        var waits: [String: BackgroundWait] = [:]
        var lines: [String: LiveLine] = [:]
        for session in sessions {
            guard let url = index.url(ofSession: session.sessionId) else { continue }

            let cached = cache[session.sessionId].flatMap { $0.recent.url == url ? $0 : nil }
            var recent = cached?.recent ?? RecentEntries(url: url)
            recent.read()
            var activity = cached?.activity ?? TranscriptActivity(keepsTaskHistory: true)
            let pid: Int32? = session.pid > 1 ? session.pid : nil
            let tasks = { () -> [SessionBackgroundTask] in
                activity.read(url)
                return activity.backgroundTasks(of: session, in: url, isProcessGone: { output in pid.map { ProcessAncestry.isOutputGone(output, under: $0) } ?? false })
            }
            if session.activity == .working { waits[session.sessionId] = BackgroundWait(entries: recent.entries, tasks: tasks) }
            lines[session.sessionId] = LiveLine(live: session, entries: recent.entries)
            activities[session.sessionId] = (activity, recent)
        }
        return (activities, waits, lines)
    }
}
