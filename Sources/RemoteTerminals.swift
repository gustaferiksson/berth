import BerthCore
import Foundation
import Network

final class RemoteTerminals {
    static let enabledKey = "remoteTerminalsEnabled"
    private static let listedSessions = 1000

    static var isShared: Bool {
        UserDefaults.standard.bool(forKey: RemoteServer.enabledKey) && UserDefaults.standard.bool(forKey: enabledKey)
    }

    private struct Key: Hashable {
        let client: ObjectIdentifier
        let id: String
    }

    private enum Lookup {
        case found(socket: String, tab: Tab.ID)
        case refused(String)
    }

    private unowned let store: Store
    private var windows: [Key: (cols: UInt16, rows: UInt16)] = [:]
    private var hosts: [Key: NWConnection] = [:]
    private var viewed: [Key: Tab.ID] = [:]
    private var tunnels: [ObjectIdentifier: TunnelExit] = [:]

    init(store: Store) {
        self.store = store
    }

    /// Nil until this Mac's sessions and tabs are back after a launch, because the other Mac drops what a library leaves out.
    func library(after known: [String: SessionSummary], marksReceived: Int) -> RemoteLibrary? {
        guard store.hasScanned, !store.isRestoringTabs else { return nil }

        // Marks live in unobserved storage; these lists change with them.
        _ = (store.pinnedSessions, store.snoozedSessions, store.archivedSessions)
        let sessions = store.sessionsByID.values.filter { !MachinePath.isElsewhere($0.cwd) }.sorted { $0.lastActivity > $1.lastActivity }.prefix(Self.listedSessions)
        let checkouts = Set(sessions.map(\.checkout))
        let roots = store.repositoryRoots.filter { checkouts.contains($0.key) }
        let listedRoots = Set(roots.values)
        let live = store.liveBySession.values.filter { !MachinePath.isElsewhere($0.cwd) }.sorted { $0.sessionId < $1.sessionId }
        let listed = Set(sessions.map(\.id))
        let pages = store.browser.sessionTabs.filter { listed.contains($0.key) }.sorted { $0.key < $1.key }.flatMap { sessionID, tabs in
            tabs.compactMap { tab -> RemotePage? in
                guard tab.elsewhere == nil, let url = tab.url, WebAddress.allows(url) else { return nil }

                return RemotePage(id: tab.id, sessionID: sessionID, url: url.absoluteString, title: tab.title, isDrivenByAgent: tab.isDrivenByAgent)
            }
        }
        let linked = listed.intersection(store.delegateSessionIDs.union(store.handoffLinks.keys))
        let sessionByTab = Dictionary(store.tabs.map { ($0.id, $0.sessionID) }) { first, _ in first }
        return RemoteLibrary(
            home: NSHomeDirectory(),
            sessionIDs: sessions.map(\.id),
            changed: sessions.filter { known[$0.id] != $0 },
            live: live,
            compacting: live.filter(\.isCompacting).map(\.sessionId),
            tabs: store.tabs.filter { $0.isHosted && $0.remote == nil }.map { tab in
                RemoteTab(id: tab.id, isShell: tab.kind == .shell, agent: tab.agent, sessionID: tab.sessionID, parentSessionID: tab.parentTabID.flatMap { sessionByTab[$0] ?? nil }, title: tab.taskTitle ?? tab.title(terminalTitle: tab.label.title, sessionTitle: nil), folder: tab.folder)
            },
            marks: Dictionary(sessions.map { ($0.id, store.marks(of: $0.id)) }) { first, _ in first },
            roots: roots,
            repositories: store.repositories.compactMapValues(\.self).filter { listedRoots.contains($0.key) },
            marksReceived: marksReceived,
            pages: Array(pages.prefix(RemotePage.maxCount)),
            // swiftlint:disable:next main_thread_file_probe - at most three checks, and an agent installed later shows up without a restart
            agents: Store.enabledAgents.filter { FileManager.default.fileExists(atPath: store.agentDirectory(for: $0).path) },
            links: Dictionary(linked.map { ($0, SessionLink(parent: store.parentLinks[$0], isDelegate: store.delegateSessionIDs.contains($0), isTakenOver: store.takenOverSessionIDs.contains($0), handoff: store.handoffLinks[$0])) }) { first, _ in first }
        )
    }

    var progress: SessionProgress {
        let isHere = { (id: String) in !MachinePath.isElsewhere(self.store.sessionsByID[id]?.cwd ?? "") }
        return SessionProgress(
            lines: store.liveLines.filter { isHere($0.key) },
            waits: store.backgroundWaits.filter { isHere($0.key) },
            watches: store.transcriptWatches.filter { isHere($0.key) }
        )
    }

    func isViewed(_ tab: Tab.ID) -> Bool {
        viewed.values.contains(tab)
    }

    func handle(_ message: MacClientMessage, from client: NWConnection) {
        switch message {
        case let .marks(sessionID, marks):
            let isNewlyDone = marks.archivedAt != nil && store.archivedAt[sessionID] == nil
            store.setMarks([sessionID: marks])
            // Done while the Macs were apart arrives without the message that closes the tab.
            if isNewlyDone, let tab = store.tab(forSession: sessionID) { store.close(tab.id) }

        case let .terminalStart(start):
            guard let reason = self.start(start) else { return }

            send(.terminalEnded(id: start.id.uuidString, reason: reason), to: client)

        case let .terminalOpen(id, cols, rows):
            windows[key(id, client)] = (cols, rows)
            Task { await open(id, for: client) }

        case let .terminalInput(id, data):
            hosts[key(id, client)]?.send(content: Data(HostFrame.input(Array(data)).encoded()), completion: .idempotent)

        case let .terminalResize(id, cols, rows):
            windows[key(id, client)] = (cols, rows)
            hosts[key(id, client)]?.send(content: Data(HostFrame.resize(cols: cols, rows: rows).encoded()), completion: .idempotent)

        case let .terminalClose(id, endsTab):
            leave(key(id, client))
            if endsTab, let tab = tab(id) { store.close(tab.id) }

        default:
            return
        }
    }

    func receive(_ frame: TunnelFrame, from client: NWConnection) {
        guard Self.isShared else { return }

        let id = ObjectIdentifier(client)
        let tunnel = tunnels[id] ?? TunnelExit { frame in
            let context = NWConnection.ContentContext(identifier: "tunnel", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
            client.send(content: frame.encoded, contentContext: context, isComplete: true, completion: .idempotent)
        }
        tunnels[id] = tunnel
        tunnel.receive(frame)
    }

    func leaveAll(of client: ObjectIdentifier? = nil) {
        for key in windows.keys where client == nil || key.client == client { leave(key) }
        for id in tunnels.keys where client == nil || id == client { tunnels.removeValue(forKey: id)?.stop() }
    }

    private func tab(_ id: String) -> Tab? {
        store.tabs.first { $0.id.uuidString == id && $0.remote == nil } ?? store.tab(forSession: id)
    }

    private func key(_ id: String, _ client: NWConnection) -> Key {
        Key(client: ObjectIdentifier(client), id: id)
    }

    private func leave(_ key: Key) {
        windows[key] = nil
        viewed[key] = nil
        hosts.removeValue(forKey: key)?.cancel()
    }

    private func start(_ start: RemoteTerminalStart) -> String? {
        guard !store.tabs.contains(where: { $0.id == start.id }) else { return nil }

        let folder = (start.folder as NSString).expandingTildeInPath
        // swiftlint:disable:next main_thread_file_probe - one check before a start; a missing folder would raise an alert nobody at this Mac answers
        guard !MachinePath.isElsewhere(folder), FileManager.default.fileExists(atPath: folder) else { return "That folder doesn’t exist on that Mac." }
        guard let agent = start.agent else {
            let selected = store.selectedTabID
            store.openShell(cwd: folder, command: start.command, id: start.id, parent: start.parentSessionID.flatMap { store.tab(forSession: $0)?.id })
            if let selected { store.selectedTabID = selected }
            return nil
        }
        guard Store.isEnabled(agent) else { return "\(agent.name) is turned off in Berth on that Mac." }

        let options = LaunchOptions(model: start.model, effort: start.effort, startsInPlan: start.startsInPlan, trustsFolder: start.trustsFolder)
        let checkout: NewSessionCheckout = switch start.checkout {
        case .main: .main
        case .worktree: .worktree
        case nil: .preferred
        }
        let opened = store.openSession(agent, cwd: folder, resuming: start.sessionID, checkout: checkout, pasting: start.prompt, options: options, selectsTab: false, replacing: start.id)
        return opened == nil ? "\(agent.name) could not be started on that Mac." : nil
    }

    private func open(_ id: String, for client: NWConnection) async {
        let key = key(id, client)
        hosts.removeValue(forKey: key)?.cancel()
        let lookup = await lookUp(id)
        guard let window = windows[key], hosts[key] == nil else { return }

        switch lookup {
        case let .refused(reason):
            leave(key)
            send(.terminalEnded(id: id, reason: reason), to: client)

        case let .found(socket, tab):
            viewed[key] = tab
            let host = NWConnection(to: .unix(path: socket), using: .tcp)
            hosts[key] = host
            host.start(queue: .main)
            host.send(content: Data(HostFrame.join(cols: window.cols, rows: window.rows).encoded()), completion: .idempotent)
            relay(host, decoder: HostFrameDecoder(), hasJoined: false, key: key, to: client)
        }
    }

    private func relay(_ host: NWConnection, decoder: HostFrameDecoder, hasJoined: Bool, key: Key, to client: NWConnection) {
        host.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            MainActor.assumeIsolated {
                guard let self, self.hosts[key] === host else { return }

                var decoder = decoder
                guard let data, let frames = try? decoder.decode(Array(data)) else { return self.lost(key, hasJoined: hasJoined, client: client) }

                var output = Data()
                var joins = hasJoined
                var hasExited = false
                for frame in frames {
                    switch frame {
                    case .hello:
                        joins = true
                        output += Data("\u{1B}c".utf8)

                    case let .output(bytes): output += bytes

                    case .exit: hasExited = true

                    default: continue
                    }
                }
                let isJoined = joins
                let isFinished = hasExited
                let next = decoder
                // Reading on only once this is sent keeps a slow link from piling output up in memory.
                self.send(.terminalOutput(id: key.id, data: output), to: client) { [weak self] in
                    guard isFinished else { return self?.relay(host, decoder: next, hasJoined: isJoined, key: key, to: client) ?? () }

                    Task { await self?.exited(key, client: client) }
                }
            }
        }
    }

    // Reopening a tab here ends its process and starts another in the same tab.
    private func exited(_ key: Key, client: NWConnection) async {
        let tab = viewed[key]
        for _ in 0..<10 where store.tabs.contains(where: { $0.id == tab }) { try? await Task.sleep(for: .milliseconds(100)) }
        guard windows[key] != nil else { return }
        guard store.tabs.contains(where: { $0.id == tab }) else {
            leave(key)
            return send(.terminalEnded(id: key.id, reason: nil), to: client)
        }

        await open(key.id, for: client)
    }

    private func lost(_ key: Key, hasJoined: Bool, client: NWConnection) {
        guard !hasJoined else {
            Task { await open(key.id, for: client) }
            return
        }

        leave(key)
        send(.terminalEnded(id: key.id, reason: "This started before Berth was updated on that Mac. Reopen it there first."), to: client)
    }

    private func lookUp(_ id: String) async -> Lookup {
        while store.isRestoringTabs || !store.hasScanned { try? await Task.sleep(for: .milliseconds(100)) }
        if UUID(uuidString: id) != nil, let tab = store.tabs.first(where: { $0.id.uuidString == id && $0.remote == nil }) {
            return tab.isHosted ? await hostSocket(of: tab.id) : .refused("It was opened before terminals were shared. Reopen it on that Mac first.")
        }
        guard store.sessionsByID[id] != nil || store.tab(forSession: id) != nil else { return .refused("It is no longer open on that Mac.") }

        let isBusy = ![.idle, nil].contains(store.liveBySession[id]?.activity)
        if let tab = store.tab(forSession: id), !tab.isHosted {
            guard !isBusy else { return .refused("It is working in a tab that was opened before terminals were shared. Try again when it is done.") }

            store.close(tab.id)
            for _ in 0..<50 where store.liveBySession[id] != nil {
                try? await Task.sleep(for: .milliseconds(100))
                store.refreshLive()
            }
        }
        if store.tab(forSession: id) == nil {
            guard !store.isLockedElsewhere(store.liveBySession[id]) else { return .refused("It is running in another terminal on that Mac.") }

            // Resuming a busy orphan asks in a modal alert, which nobody at this Mac would answer.
            guard !isBusy || !store.orphanedSessionIDs.contains(id) else { return .refused("It is still running without a terminal on that Mac. Try again when it is done.") }

            store.activate(.session(id), selectsTab: false)
        }
        for _ in 0..<50 where store.tab(forSession: id) == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let tab = store.tab(forSession: id) else { return .refused("It could not be opened on that Mac.") }

        return await hostSocket(of: tab.id)
    }

    private func hostSocket(of id: Tab.ID) async -> Lookup {
        guard let socket = store.hostSocket(of: id) else { return .refused("That Mac can’t share terminals.") }

        for _ in 0..<100 {
            if await Task.detached(operation: { SessionHost.probe(socketPath: socket) != nil }).value { return .found(socket: socket, tab: id) }

            try? await Task.sleep(for: .milliseconds(100))
        }
        return .refused("It did not start on that Mac.")
    }

    func send(_ message: MacServerMessage, to client: NWConnection, then next: (@MainActor @Sendable () -> Void)? = nil) {
        guard let data = try? JSONEncoder().encode(RemoteServerMessage.mac(message)) else { return }

        let context = NWConnection.ContentContext(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        client.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in
            MainActor.assumeIsolated { next?() }
        })
    }
}
