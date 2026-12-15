import Foundation

extension TranscriptActivity {
    static let replAgentSilence: TimeInterval = 15 * 60

    // A Code Mode script's inner Agent calls reach the transcript only when the script ends, so a running one is read from the subagent folder
    func replAgents(in subagents: URL, of live: LiveSession?, now: Date = .now, progress: [String: AgentLog] = [:]) -> [RemoteTask] {
        guard let live, let startedAt = live.startedAt.map({ Date(timeIntervalSince1970: $0 / 1000) }),
              let files = try? FileManager.default.contentsOfDirectory(at: subagents, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey])
        else { return [] }

        return files.compactMap { log -> RemoteTask? in
            let name = log.lastPathComponent
            guard name.hasPrefix("agent-"), name.hasSuffix(".jsonl") else { return nil }

            let id = String(name.dropFirst("agent-".count).dropLast(".jsonl".count))
            let dates = try? log.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            guard let started = dates?.creationDate, started >= startedAt,
                  let modified = dates?.contentModificationDate, now.timeIntervalSince(modified) < Self.replAgentSilence,
                  running[id] == nil, ended[id] == nil, Self.subagentOutcome(agent: id, in: subagents) == nil,
                  let meta = try? JSONSerialization.jsonObject(with: Data(contentsOf: subagents.appending(path: "agent-\(id).meta.json"))) as? [String: Any],
                  let toolUseID = meta["toolUseId"] as? String, toolUseID.hasPrefix("repl_")
            else { return nil }

            return RemoteTask(id: id, kind: RemoteTask.agent, title: meta["description"] as? String ?? "Agent", started: started, agentType: meta["agentType"] as? String, toolCount: progress[id]?.toolCount, tokens: progress[id]?.tokens, call: progress[id]?.calls.last, toolUseID: toolUseID)
        }
        .sorted { ($0.started, $0.id) < ($1.started, $1.id) }
    }
}
