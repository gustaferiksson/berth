import BerthCore
import Foundation

/// Answers what another Mac asks about the sessions of this one.
final class RemoteSessions {
    private unowned let store: Store
    private var logs: [String: ActivityLog] = [:]
    private var tasks: [String: TranscriptActivity] = [:]

    init(store: Store) {
        self.store = store
    }

    func forget() {
        logs = [:]
        tasks = [:]
    }

    func answer(_ call: SessionCall, id: UUID, of sessionID: String) async -> Data? {
        let value = await answer(call, of: sessionID)
        return await Task.detached { try? JSONEncoder().encode(RemoteServerMessage.mac(.answer(id: id, value: value))) }.value
    }

    private func answer(_ call: SessionCall, of sessionID: String) async -> Data? {
        switch call {
        case let .commands(folder, agent):
            let home = FileManager.default.homeDirectoryForCurrentUser
            return await encoded(Task.detached { SlashCommand.load(home: home, folder: URL(filePath: folder, directoryHint: .isDirectory), harness: agent.harness) }.value)

        case let .files(folder):
            return await encoded(FileCompletion.list(in: folder))

        case let .models(agent):
            await store.loadModelCatalog(for: agent)
            return await encoded(store.modelCatalogs[agent])

        case .now:
            return await encoded(Date.now)

        case .clear:
            guard let tab = store.tab(forSession: sessionID), tab.agent.harness.claimsNewSession else { return nil }

            store.unclaim(tab.id, clearedAt: .now - 2)
            return await encoded(true)

        case .processes:
            guard let tab = store.tab(forSession: sessionID) else { return nil }

            return await encoded(SessionProcesses(tasks: store.terminalTasks(of: tab), foreground: store.foreground(ofSession: sessionID)))

        default:
            break
        }

        let session = store.sessionsByID[sessionID]
        let tab = store.tab(forSession: sessionID)
        guard let folder = tab?.cwd ?? session?.cwd, !MachinePath.isElsewhere(folder), let agent = tab?.agent ?? session?.agent,
              let reader = store.reader(ofSession: sessionID, agent: agent)
        else { return nil }

        let live = store.liveBySession[sessionID]
        switch call {
        case let .transcript(after, queue):
            return await encoded(resolved(reader.transcript(after: after, queue: queue), in: folder))

        case let .earlier(before):
            return await encoded(resolved(reader.earlier(before: before), in: folder))

        case let .state(recorded):
            guard let read = await reader.state(live: live, recorded: recorded, after: logs[sessionID] ?? ActivityLog()) else { return nil }

            logs[sessionID] = read.log
            var state = read.state
            state.trackedMode = tab.flatMap { store.trackedMode(of: $0.id) }
            state.permissionModeCycle = store.permissionModeCycle
            return await encoded(state)

        case let .toolOutput(id):
            return await encoded(reader.toolOutput(id))

        case let .toolImage(id, variant, line):
            return await encoded(reader.toolImage(id, variant: variant, line: line))

        case let .promptImage(entryID, index, line):
            return await encoded(reader.promptImage(entryID: entryID, index: index, line: line))

        case let .subagent(agentID, toolUseID):
            return await encoded(reader.subagent(agentID: agentID, toolUseID: toolUseID))

        case let .subagentTranscript(subagent, after, queue):
            guard let known = await reader.subagent(agentID: subagent.id, toolUseID: nil) else { return nil }

            return await encoded(reader.transcript(of: known, after: after, queue: queue))

        case .tasks:
            guard let (found, activity) = await reader.tasks(live: live, after: tasks[sessionID] ?? TranscriptActivity(keepsTaskHistory: true)) else { return nil }

            tasks[sessionID] = activity
            return await encoded(found)

        case let .taskOutput(file):
            return await encoded(reader.taskOutput(file))

        case let .stopTask(output):
            guard let live else { return nil }

            return await encoded(reader.stopTask(writing: output, live: live))

        case let .stopShell(id):
            if let tab, await store.stopTerminalTask(id, of: tab) { return await encoded(true) }
            guard let live else { return nil }

            return await encoded(reader.stopShell(id, live: live))

        case .excerpt:
            return await encoded(reader.excerpt())

        case .path:
            return await encoded(reader.path())

        case .tail:
            return await encoded(reader.tail())

        case .advisorModel:
            return await encoded(Task.detached { [directory = Store.claudeDirectory] in AdvisorModel.load(claudeDirectory: directory, folder: folder) }.value)

        case .commands, .files, .models, .processes, .now, .clear:
            return nil
        }
    }

    private func resolved(_ chunk: TranscriptTail.Chunk?, in folder: String) async -> TranscriptTail.Chunk? {
        guard var chunk else { return nil }

        let entries = chunk.entries
        chunk.entries = await Task.detached { entries.map { FileMentions.resolve($0, folder: folder) } }.value
        return chunk
    }

    @concurrent private nonisolated func encoded(_ value: (some Encodable & Sendable)?) async -> Data? {
        value.flatMap { try? JSONEncoder().encode($0) }
    }
}
