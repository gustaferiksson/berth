import BerthCore
import Foundation
import Network

/// Reads, git commands and file watches that another Mac runs here.
final class RemoteCalls {
    private static let maxPaths = 500
    private static let maxPending = 64

    private struct Reply {
        let id: UUID
        let data: Data
        let hasFailed: Bool
        var sent = 0
    }

    private final class Watch {
        let root: String
        var watcher: FileWatcher?
        var ignored: Set<String> = []
        var changed: Set<String> = []
        var isReporting = false

        init(root: String) {
            self.root = root
        }
    }

    private final class Client {
        let connection: NWConnection
        var requests: [UUID: Data] = [:]
        var replies: [Reply] = []
        var isReplying = false
        var watches: [UUID: Watch] = [:]

        init(connection: NWConnection) {
            self.connection = connection
        }
    }

    private unowned let store: Store
    private var clients: [ObjectIdentifier: Client] = [:]

    init(store: Store) {
        self.store = store
    }

    func handle(_ message: MacClientMessage, from connection: NWConnection) {
        let client = clients[ObjectIdentifier(connection)] ?? Client(connection: connection)
        clients[ObjectIdentifier(connection)] = client
        switch message {
        case let .request(id, chunk, isLast): receive(chunk, isLast: isLast, of: id, from: client)
        case let .watch(id, paths, latency): watch(paths, latency: latency, as: id, for: client)
        case let .unwatch(id): client.watches[id] = nil
        default: return
        }
    }

    func leaveAll(of client: ObjectIdentifier? = nil) {
        for (id, left) in clients where client == nil || client == id {
            clients[id] = nil
            left.replies = []
            left.watches = [:]
        }
    }

    private func receive(_ chunk: Data, isLast: Bool, of id: UUID, from client: Client) {
        client.requests[id, default: Data()].append(chunk)
        guard let data = client.requests[id], isLast || data.count > MachineCall.maxBytes || client.requests.count > Self.maxPending else { return }

        client.requests[id] = nil
        Task {
            let (result, hasFailed) = await Self.answer(data) { [weak self] in await self?.edits(ofSession: $0) ?? SessionEdits(repositories: [:], files: []) }
            reply(Reply(id: id, data: result, hasFailed: hasFailed), to: client)
        }
    }

    @concurrent private nonisolated static func answer(_ data: Data, edits: @Sendable (String) async throws -> SessionEdits) async -> (Data, hasFailed: Bool) {
        do {
            guard data.count <= MachineCall.maxBytes else { throw ReviewGitError.elsewhere(message: "That is too much to send at once.") }

            return try await (JSONDecoder().decode(MachineCall.self, from: data).run(edits: edits), false)
        } catch {
            return ((try? JSONEncoder().encode(error as? ReviewGitError ?? .elsewhere(message: error.localizedDescription))) ?? Data(), true)
        }
    }

    private func edits(ofSession sessionID: String) async -> SessionEdits? {
        await store.edits(ofSession: sessionID, by: store.sessionsByID[sessionID]?.agent ?? .claude)
    }

    private func reply(_ reply: Reply, to client: Client) {
        guard clients[ObjectIdentifier(client.connection)] === client else { return }

        client.replies.append(reply)
        guard !client.isReplying else { return }

        client.isReplying = true
        Task { await sendReplies(to: client) }
    }

    // One chunk at a time and the rest to the back of the line, so terminals and small replies pass a large file.
    private func sendReplies(to client: Client) async {
        while !client.replies.isEmpty {
            var reply = client.replies.removeFirst()
            let chunk = Data(reply.data.dropFirst(reply.sent).prefix(MachineCall.chunkBytes))
            reply.sent += chunk.count
            guard reply.sent == reply.data.count else {
                client.replies.append(reply)
                await Self.send(.part(id: reply.id, data: chunk), to: client.connection)
                continue
            }

            if reply.hasFailed { await Self.send(.part(id: reply.id, data: chunk), to: client.connection) }
            await Self.send(.answer(id: reply.id, value: reply.hasFailed ? nil : chunk), to: client.connection)
        }
        client.isReplying = false
    }

    private func watch(_ paths: [String], latency: TimeInterval, as id: UUID, for client: Client) {
        guard let root = paths.first, paths.count <= Self.maxPending, paths.allSatisfy(MachineCall.isLocal), client.watches.count < Self.maxPending else { return }

        let watch = Watch(root: root)
        watch.watcher = FileWatcher(paths: paths, latency: min(max(latency, 0.1), 5)) { [weak self, weak watch, weak client] changed in
            guard let watch, let client else { return }

            self?.note(changed, by: id, watch, for: client)
        }
        client.watches[id] = watch
        Task { watch.ignored = await Self.ignored(in: root) }
    }

    private func note(_ paths: [String], by id: UUID, _ watch: Watch, for client: Client) {
        // A Mac that sleeps takes nothing for a while. The root alone says as much as thousands of paths.
        watch.changed = watch.changed.count + paths.count > Self.maxPaths * 20 ? [watch.root] : watch.changed.union(paths)
        guard !watch.isReporting else { return }

        watch.isReporting = true
        Task { await report(watch, as: id, to: client) }
    }

    private func report(_ watch: Watch, as id: UUID, to client: Client) async {
        while client.watches[id] === watch, !watch.changed.isEmpty {
            let changed = watch.changed
            watch.changed = []
            let relevant = await Self.relevant(changed, ignoring: watch.ignored)
            guard !relevant.isEmpty else { continue }

            await Self.send(.changed(id: id, paths: relevant.count > Self.maxPaths ? [watch.root] : relevant), to: client.connection)
            watch.ignored = await Self.ignored(in: watch.root)
        }
        watch.isReporting = false
    }

    @concurrent private nonisolated static func ignored(in root: String) async -> Set<String> {
        await Set((try? ReviewGit.ignoredDirectories(in: root)) ?? [])
    }

    @concurrent private nonisolated static func relevant(_ paths: Set<String>, ignoring ignored: Set<String>) async -> [String] {
        paths.filter { path in
            let folder = path + "/"
            return !folder.indices.contains { folder[$0] == "/" && ignored.contains(String(folder[...$0])) }
        }
    }

    @concurrent private nonisolated static func send(_ message: MacServerMessage, to connection: NWConnection) async {
        guard let data = try? JSONEncoder().encode(RemoteServerMessage.mac(message)) else { return }

        let context = NWConnection.ContentContext(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        await withCheckedContinuation { continuation in
            connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in continuation.resume() })
        }
    }
}
