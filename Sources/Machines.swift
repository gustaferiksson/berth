import AppKit
import BerthCore

@Observable
final class Machines {
    private(set) var connections: [MachineConnection] = []
    @ObservationIgnored private unowned let store: Store
    @ObservationIgnored private var marksSync: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init(store: Store) {
        self.store = store
        MachineLink.connect { [weak self] call, machine in
            guard let connection = await self?.connections.first(where: { $0.machine.name == machine }) else { throw ReviewGitError.elsewhere(message: "\(machine) is not connected.") }

            return try await connection.perform(call)
        }
    }

    /// False until every other Mac has listed its sessions once, when what is saved about an unknown session may still be theirs.
    var haveListed: Bool { connections.allSatisfy { $0.home != nil } }
    var sessions: [SessionSummary] { connections.flatMap(\.sessions.values) }
    var live: [LiveSession] { connections.flatMap(\.live) }
    var roots: [String: String] { connections.reduce(into: [:]) { $0.merge($1.roots) { $1 } } }

    func start() {
        let saved = UserDefaults.standard.data(forKey: Machine.storageKey).flatMap { try? JSONDecoder().decode([Machine].self, from: $0) } ?? []
        for machine in saved { connect(to: machine) { await Task.detached { MachineToken.read(machine.id) }.value } }
        let reconnect: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in for connection in self?.connections ?? [] { connection.reconnectIfNeeded() } }
        }
        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil, using: reconnect),
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil, using: reconnect),
        ]
    }

    func connect(to machine: Machine, token: @escaping () async -> String?) {
        let connection = MachineConnection(machine: machine, token: token) { [weak self] library, connection in
            self?.store.apply(library, of: connection)
        } onProgress: { [weak self] in
            self?.store.refreshBackgroundWaits()
            self?.store.refreshPullRequestWatches()
        }
        connection.onSimulatorBoot = { [weak self] session in
            guard let store = self?.store, store.canShowAgentSimulator(in: session) else { return }

            store.showSimulatorPane()
        }
        connection.onTunnel = { [weak self] in self?.store.browser.reloadFailedPages(on: machine.id) }
        connection.onAccessRequests = { [weak self, weak connection] requests in
            if let connection { self?.store.show(requests, of: connection) }
        }
        connection.onLost = { [weak self] in
            self?.store.refreshLive()
            self?.store.refreshBackgroundWaits()
        }
        connection.onCodexUsage = { [weak self] in
            guard let store = self?.store else { return }

            store.codexUsageReadAt = .distantPast
            Task { await store.refreshCodexUsage() }
        }
        connection.liveActivityClaim = { [weak self] in self?.store.remote.push.claim }
        connection.onLiveActivityTokens = { [weak self] in self?.store.remote.push.adopt($0) }
        connections.append(connection)
        connection.connect()
    }

    func connection(for path: String) -> MachineConnection? {
        MachinePath.split(path).flatMap { split in connections.first { $0.machine.name == split.machine } }
    }

    func canReach(_ path: String) -> Bool {
        guard MachinePath.isElsewhere(path) else { return true }

        return connection(for: path).map { $0.state == .connected && $0.sharesFiles } ?? false
    }

    /// Returns why the Mac could not be added.
    func add(link: String, name: String) -> String? {
        guard let pairing = RemotePairing.parse(link.trimmingCharacters(in: .whitespacesAndNewlines)) else { return "That is not a Berth link. Copy it from Berth’s Remote settings on the other Mac." }
        guard pairing.token != UserDefaults.standard.string(forKey: RemoteServer.tokenKey) else { return "That is this Mac’s own link. If the other Mac was set up as a copy of this one, choose Regenerate Token there and copy a new link." }

        let host = pairing.url.host()?.split(separator: ".").first.map(String.init) ?? "Mac"
        let typed = name.replacing("/", with: "-").trimmingCharacters(in: .whitespaces)
        let machine = Machine(id: UUID(), name: typed.isEmpty ? host : typed, url: pairing.url)
        guard !connections.contains(where: { $0.machine.name == machine.name }) else { return "There is already a Mac named \(machine.name)." }
        guard MachineToken.save(pairing.token, for: machine.id) else { return "The link could not be saved in the Keychain." }

        connect(to: machine) { pairing.token }
        save()
        return nil
    }

    func remove(_ id: Machine.ID) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }

        let connection = connections.remove(at: index)
        connection.disconnect()
        RepositoryRoot.forget(machine: connection.machine.name)
        store.statusCache.summaries = store.statusCache.summaries.filter { MachinePath.split($0.key)?.machine != connection.machine.name }
        connection.tunnel.stop()
        MachineToken.delete(id)
        save()
        for tab in store.tabs where tab.remote?.connection === connection { store.close(tab.id, cause: .terminalExit) }
        store.browser.leave(id)
        store.refresh()
    }

    // Marks change several at a time, so they are compared once they settle.
    func marksDidChange() {
        guard !connections.isEmpty, marksSync == nil else { return }

        marksSync = Task {
            marksSync = nil
            shareMarks()
        }
    }

    func shareMarks() {
        for connection in connections {
            for (id, known) in connection.marks {
                let marks = store.marks(of: id)
                if marks != known { connection.share(marks, of: id) }
            }
        }
    }

    private func save() {
        guard store.persistsTabs else { return }

        UserDefaults.standard.set(try? JSONEncoder().encode(connections.map(\.machine)), forKey: Machine.storageKey)
    }
}
