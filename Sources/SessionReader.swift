import BerthCore
import Foundation
import GhosttyTerminal

struct ActivityLog: Sendable {
    var activity = TranscriptActivity(scope: .sinceLastCompaction)
    var agents: [String: AgentLog] = [:]
}

/// Reads what a session wrote and runs, on this Mac or on the Mac that runs it.
struct SessionReader: Equatable {
    enum Source {
        case here(root: URL, transcript: URL)
        case there(MachineConnection)
    }

    let sessionID: String
    let harness: Harness
    let source: Source

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.sessionID == rhs.sessionID else { return false }

        return switch (lhs.source, rhs.source) {
        case let (.here(_, left), .here(_, right)): left == right
        case let (.there(left), .there(right)): left === right
        default: false
        }
    }

    /// False while a Mac that is away leaves unanswered whether there is anything to read.
    var isReachable: Bool {
        if case let .there(connection) = source { connection.state == .connected } else { true }
    }

    func transcript(after offset: Int?, queue: [String]) async -> TranscriptTail.Chunk? {
        switch source {
        case let .there(connection):
            await connection.ask(.transcript(after: offset, queue: queue), of: sessionID)

        case let .here(_, transcript):
            await Task.detached { [harness] in
                harness.usesTranscriptActivity
                    ? TranscriptTail.read(transcript, after: offset, queue: queue, includesCompaction: true)
                    : harness.readTranscript?(transcript, offset, queue)
            }.value
        }
    }

    func earlier(before: Int) async -> TranscriptTail.Chunk? {
        switch source {
        case let .there(connection): await connection.ask(.earlier(before: before), of: sessionID)
        case let .here(_, transcript): await Task.detached { [harness] in harness.readEarlier?(transcript, before, TranscriptTail.earlierBytes) }.value
        }
    }

    func state(live: LiveSession?, recorded: Set<String>, after log: ActivityLog) async -> (state: SessionState, log: ActivityLog)? {
        switch source {
        case let .there(connection):
            let state: SessionState? = await connection.ask(.state(recorded: recorded), of: sessionID)
            return state.map { ($0, log) }

        case let .here(root, transcript):
            let catalogDirectory = Store.claudeDirectory.appending(path: "cache/model-catalog")
            return await Task.detached { [harness, sessionID] in
                let pid = live?.pid
                var state = SessionState()
                var log = log
                if harness.usesTranscriptActivity {
                    let result = TranscriptActivity.report(transcript, previous: log.activity, logs: log.agents, live: live, catalogDirectory: catalogDirectory, isProcessGone: { output in pid.map { ProcessAncestry.isOutputGone(output, under: $0) } ?? false })
                    log = ActivityLog(activity: result.activity, agents: result.logs)
                    state.report = result.report
                    state.permissionMode = result.activity.permissionMode
                    state.permissionModeRecords = result.activity.permissionModeRecords
                    state.runningScripts = result.activity.runningScripts
                    let hasRunningAgent = result.report.tasks.contains { $0.kind == RemoteTask.agent }
                    state.shells = live == nil ? [] : pid.map { ProcessShells.running(under: $0, session: sessionID, transcript: hasRunningAgent || live?.status == "busy" || live?.status == "waiting" ? transcript : nil, recorded: recorded) }
                }
                state.tasks = harness.supports(.backgroundTasks) ? harness.readTasks?(root, transcript) : nil
                state.approval = live?.status == "waiting" ? harness.readApproval?(transcript) : nil
                return (state, log)
            }.value
        }
    }

    func toolOutput(_ id: String) async -> RemoteToolOutput? {
        switch source {
        case let .there(connection): await connection.ask(.toolOutput(id: id), of: sessionID)
        case let .here(_, transcript): await Task.detached { [harness] in harness.readToolOutput(id, transcript) }.value
        }
    }

    func toolImage(_ id: String, variant: RemoteImageVariant, line: Range<Int>?) async -> Data? {
        switch source {
        case let .there(connection): await connection.ask(.toolImage(id: id, variant: variant, line: line), of: sessionID)
        case let .here(_, transcript): await Task.detached { [harness] in harness.readImage(id, variant, transcript, line) }.value
        }
    }

    func promptImage(entryID: String, index: Int, line: Range<Int>) async -> Data? {
        switch source {
        case let .there(connection): await connection.ask(.promptImage(entryID: entryID, index: index, line: line), of: sessionID)
        case let .here(_, transcript): await Task.detached { TranscriptImages.promptImage(entryID: entryID, index: index, in: transcript, line: line) }.value
        }
    }

    func subagent(agentID: String?, toolUseID: String?) async -> Subagent? {
        switch source {
        case let .there(connection): await connection.ask(.subagent(agentID: agentID, toolUseID: toolUseID), of: sessionID)
        case let .here(root, transcript): await Task.detached { [harness] in harness.locateSubagent(root, transcript, agentID, toolUseID) }.value
        }
    }

    func transcript(of subagent: Subagent, after offset: Int?, queue: [String]) async -> SubagentReading? {
        switch source {
        case let .there(connection):
            await connection.ask(.subagentTranscript(subagent, after: offset, queue: queue), of: sessionID)

        case let .here(root, transcript):
            await Task.detached { [harness] in
                SubagentReading(chunk: harness.readSubagentTranscript(subagent.url, offset, queue), subagent: harness.locateSubagent(root, transcript, subagent.id, nil))
            }.value
        }
    }

    func tasks(live: LiveSession?, after activity: TranscriptActivity) async -> (tasks: [SessionBackgroundTask], activity: TranscriptActivity)? {
        switch source {
        case let .there(connection):
            let tasks: [SessionBackgroundTask]? = await connection.ask(.tasks, of: sessionID)
            return tasks.map { ($0, activity) }

        case let .here(_, transcript):
            return await Task.detached {
                let pid = live.map(\.pid).flatMap { $0 > 1 ? $0 : nil }
                var activity = activity
                activity.read(transcript)
                return (activity.backgroundTasks(of: live, in: transcript, isProcessGone: { output in pid.map { ProcessAncestry.isOutputGone(output, under: $0) } ?? false }), activity)
            }.value
        }
    }

    func taskOutput(_ file: URL) async -> String? {
        switch source {
        case let .there(connection): await connection.ask(.taskOutput(file), of: sessionID)
        case .here: await Task.detached { TaskOutput.tail(file, maxBytes: 64 << 10, maxLines: 500) }.value
        }
    }

    func stopTask(writing output: URL, live: LiveSession) async -> Bool {
        switch source {
        case let .there(connection): await connection.ask(.stopTask(output: output), of: sessionID) ?? false
        case .here: await Task.detached { await ProcessAncestry.stopShell(writing: output, under: live.pid) }.value
        }
    }

    func stopShell(_ id: String, live: LiveSession) async -> Bool {
        switch source {
        case let .there(connection): await connection.ask(.stopShell(id: id), of: sessionID) ?? false
        case .here: await Task.detached { [sessionID] in await ProcessShells.stop(id: id, under: live.pid, session: sessionID) }.value
        }
    }

    func excerpt() async -> SessionExcerpt? {
        switch source {
        case let .there(connection): await connection.ask(.excerpt, of: sessionID)
        case let .here(_, transcript): await Task.detached { [harness] in SessionExcerpt(harness.readTranscript?(transcript, nil, [])?.entries ?? []) }.value
        }
    }

    /// The clock that dates the transcript.
    func now() async -> Date {
        if case let .there(connection) = source { await connection.ask(.now, of: sessionID) ?? .now } else { .now }
    }

    func path() async -> String? {
        switch source {
        case let .there(connection): await connection.ask(.path, of: sessionID)
        case let .here(_, transcript): transcript.path
        }
    }

    func tail() async -> Data? {
        switch source {
        case let .there(connection):
            await connection.ask(.tail, of: sessionID)

        case let .here(_, transcript):
            await Task.detached {
                guard let handle = try? FileHandle(forReadingFrom: transcript), let size = try? handle.seekToEnd() else { return nil }

                defer { try? handle.close() }
                try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
                return try? handle.readToEnd()
            }.value
        }
    }

    func watch(_ subagent: Subagent, onChange: @escaping ([String]) -> Void) -> AnyObject {
        switch source {
        case let .there(connection): TranscriptWatch(connection, onChange: onChange)
        case .here: FileWatcher(paths: [subagent.url.deletingLastPathComponent().path], latency: 0.3, onChange: onChange)
        }
    }
}

final class TranscriptWatch {
    private let connection: MachineConnection
    private let id = UUID()

    init(_ connection: MachineConnection, onChange: @escaping ([String]) -> Void) {
        self.connection = connection
        connection.watchTranscripts(id, onChange: onChange)
    }

    isolated deinit {
        connection.watchTranscripts(id, onChange: nil)
    }
}

extension Store {
    func reader(ofSession sessionID: String, agent: Agent) -> SessionReader? {
        let folder = tab(forSession: sessionID)?.cwd ?? sessionsByID[sessionID]?.cwd ?? ""
        guard !MachinePath.isElsewhere(folder) else {
            return machines.connection(for: folder).map { SessionReader(sessionID: sessionID, harness: agent.harness, source: .there($0)) }
        }

        let index = sessionIndex(for: agent)
        return index.url(ofSession: sessionID).map { SessionReader(sessionID: sessionID, harness: agent.harness, source: .here(root: index.root, transcript: $0)) }
    }

    /// Calls back with the transcripts that changed, or with none when any may have.
    func watchTranscripts(of tab: Tab, onChange: @escaping ([String]) -> Void) -> AnyObject {
        guard let connection = machines.connection(for: tab.cwd) else {
            return FileWatcher(paths: [sessionIndex(for: tab.agent).root.path], latency: 0.3, onChange: onChange)
        }

        return TranscriptWatch(connection, onChange: onChange)
    }

    /// The tasks a harness without transcript records runs in its terminal.
    func terminalTasks(of tab: Tab) async -> [RemoteTask] {
        guard let sessionID = tab.sessionID, let process = tab.agent.harness.readyTerminalProcess?(tab.label.title),
              let rollout = sessionIndex(for: tab.agent).url(ofSession: sessionID)
        else { return [] }

        #if DEBUG
        if let tasks = fakeTerminalTasks[sessionID] { return tasks }
        #endif

        let socket = hostSocket(of: tab.id)
        let isHosted = tab.isHosted
        return await Task.detached {
            let root: Int32
            if isHosted {
                guard let socket, let host = SessionHost.probe(socketPath: socket) else { return [] }

                root = host.child
            } else {
                root = ProcessInfo.processInfo.processIdentifier
            }
            return ProcessAncestry.terminalTasks(for: rollout, under: root, named: process.name, excluding: process.excludedChildren)
        }.value
    }

    func stopTerminalTask(_ id: String, of tab: Tab) async -> Bool {
        guard await terminalTasks(of: tab).contains(where: { $0.id == id }) else { return false }

        return await Task.detached { await ProcessAncestry.stopTerminalTask(id) }.value
    }

    func foreground(ofSession sessionID: String) async -> ProcessShells.Foreground? {
        guard let live = liveBySession[sessionID], live.status == "busy", live.pid > 1 else { return nil }

        return await Task.detached { ProcessShells.foreground(under: live.pid, session: sessionID) }.value
    }
}
