import Foundation

private let resumeGrace: TimeInterval = 5

public extension TranscriptActivity {
    static func report(_ url: URL, previous: Self, logs previousLogs: [String: AgentLog], live: LiveSession?, catalogDirectory: URL, modeCycle: PermissionModeCycle = PermissionModeCycle(), isProcessGone: (URL) -> Bool = { _ in false }) -> (activity: Self, logs: [String: AgentLog], report: RemoteActivity) {
        var activity = previous
        activity.read(url)
        let subagents = url.deletingPathExtension().appending(path: "subagents")
        let agents = activity.runningAgentIDs + activity.replAgents(in: subagents, of: live).map(\.id)
        var logs = previousLogs.filter { agents.contains($0.key) }
        for agent in agents { logs[agent, default: AgentLog()].read(subagents.appending(path: "agent-\(agent).jsonl")) }
        let finished = Set(activity.runningAgentIDs.filter { Self.subagentOutcome(agent: $0, in: subagents) != nil })
        let catalogs = ((try? FileManager.default.contentsOfDirectory(at: catalogDirectory, includingPropertiesForKeys: nil)) ?? []).compactMap { try? Data(contentsOf: $0) }
        let window = activity.model.flatMap { catalogModel($0, catalogs: catalogs).window }
        return (activity, logs, RemoteActivity(tasks: activity.tasks(of: live, now: .now, progress: logs, isProcessGone: isProcessGone) { finished.contains($0) } + activity.replAgents(in: subagents, of: live, progress: logs), context: activity.context(window: window), permissionMode: activity.permissionMode, permissionModes: activity.permissionMode.map { modeCycle.reachable(from: $0) }))
    }

    internal static func subagentOutcome(agent: String, in subagents: URL) -> SessionBackgroundTask.Status? {
        guard agent.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil else { return nil }

        let metaURL = subagents.appending(path: "agent-\(agent).meta.json")
        let meta = (try? JSONSerialization.jsonObject(with: Data(contentsOf: metaURL))) as? [String: Any]
        let stopped = meta?["stoppedByUser"] as? Bool == true
        guard meta?["finished"] as? Bool == true || stopped else { return nil }

        let logURL = subagents.appending(path: "agent-\(agent).jsonl")
        let metaDate = (try? metaURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let logDate = (try? logURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let metaDate, let logDate, logDate > metaDate.addingTimeInterval(resumeGrace) { return nil }

        return stopped ? .stopped : .completed
    }
}
