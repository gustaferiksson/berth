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
    }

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
        let connection = MachineConnection(machine: machine, token: token) { [weak self] in self?.store.applyLibrary(of: $0) }
        connections.append(connection)
        connection.connect()
    }

    func connection(for path: String) -> MachineConnection? {
        MachinePath.split(path).flatMap { split in connections.first { $0.machine.name == split.machine } }
    }

    /// Returns why the Mac could not be added.
    func add(link: String, name: String) -> String? {
        guard let pairing = RemotePairing.parse(link.trimmingCharacters(in: .whitespacesAndNewlines)) else { return "That is not a Berth link. Copy it from Berth’s Remote settings on the other Mac." }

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
        MachineToken.delete(id)
        save()
        for tab in store.tabs where tab.remote?.connection === connection { store.close(tab.id, cause: .terminalExit) }
        store.refresh()
    }

    // Marks change several at a time, so this compares them once they settle.
    func marksDidChange() {
        guard !connections.isEmpty, marksSync == nil else { return }

        marksSync = Task {
            marksSync = nil
            for connection in connections where connection.state == .connected {
                for id in connection.sessions.keys {
                    let marks = store.marks(of: id)
                    guard connection.marks[id] != nil, connection.marks[id] != marks else { continue }

                    connection.marks[id] = marks
                    connection.send(.marks(sessionID: id, marks: marks))
                }
            }
        }
    }

    private func save() {
        guard store.persistsTabs else { return }

        UserDefaults.standard.set(try? JSONEncoder().encode(connections.map(\.machine)), forKey: Machine.storageKey)
    }
}
