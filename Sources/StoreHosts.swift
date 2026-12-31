import BerthCore
import BerthUI
import Foundation
import GhosttyTerminal

extension Store {
    static let hostsDirectory = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "hosts").path

    #if DEBUG
    private static let isHostingAllowed = (Snapshot.output == nil && SettingsSnapshot.output == nil) || UserDefaults.standard.string(forKey: "snapshotHost") != nil || UserDefaults.standard.string(forKey: "snapshotTerminalResize") == "hosted" || UserDefaults.standard.string(forKey: "snapshotMachine") == "server"
    #else
    private static let isHostingAllowed = true
    #endif

    // Local Network privacy charges a hosted session to the build that spawned it and allows it only while that build is the installed one
    static let build: String? = {
        guard let header = _dyld_get_image_header(0) else { return nil }

        var command = UnsafeRawPointer(header) + MemoryLayout<mach_header_64>.size
        for _ in 0..<header.pointee.ncmds {
            let load = command.loadUnaligned(as: load_command.self)
            if load.cmd == UInt32(LC_UUID) { return UUID(uuid: command.loadUnaligned(as: uuid_command.self).uuid).uuidString }

            command += Int(load.cmdsize)
        }
        return nil
    }()

    private static var hostTool: String? {
        let tool = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "berth-host").path
        return tool.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
    }

    static var zshIntegrationEnvironment: [String: String] {
        guard let resources = GhosttyRuntimeResources.directoryURL else { return [:] }

        let integration = resources.appending(path: "shell-integration/zsh").path
        let userDotDir = ProcessInfo.processInfo.environment["ZDOTDIR"]
        return ["ZDOTDIR": integration].merging(userDotDir.map { ["GHOSTTY_ZSH_ZDOTDIR": $0] } ?? [:]) { current, _ in current }
    }

    func hostLaunch(_ command: String?, id: UUID) -> (command: String?, isHosted: Bool) {
        guard BerthServer.isThisProcess || UserDefaults.standard.bool(forKey: GeneralSettings.keepsSessionsRunningKey) || RemoteTerminals.isShared, let tool = Self.hostTool, hostSocket(of: id) != nil else { return (command, false) }

        return (SessionHost.newCommand(tool: tool, directory: Self.hostsDirectory, id: id.uuidString, command: command ?? "/bin/zsh -il", build: Self.build, attaches: !BerthServer.isThisProcess), true)
    }

    func hostSocket(of id: UUID) -> String? {
        guard Self.isHostingAllowed else { return nil }

        return try? SessionHost.socketPath(directory: Self.hostsDirectory, id: id.uuidString)
    }

    func attachCommand(of id: UUID) -> String? {
        guard hostSocket(of: id) != nil else { return nil }

        return Self.hostTool.map { SessionHost.attachCommand(tool: $0, directory: Self.hostsDirectory, id: id.uuidString, attaches: !BerthServer.isThisProcess) }
    }

    func refreshHostedDirectories() async {
        let sockets = tabs.compactMap { tab in tab.kind == .shell && tab.isHosted ? hostSocket(of: tab.id).map { (tab.id, $0) } : nil }
        guard !sockets.isEmpty else { return }

        let directories = await Task.detached {
            sockets.compactMap { id, socket in
                SessionHost.probe(socketPath: socket).flatMap { ProcessAncestry.workingDirectory(of: $0.child) }.map { (id, $0) }
            }
        }.value
        for (id, directory) in directories {
            guard let index = tabs.firstIndex(where: { $0.id == id }), tabs[index].cwd != directory else { continue }

            tabs[index].cwd = directory
        }
    }

    struct SavedTab: Codable {
        let id: UUID?
        let kind: Tab.Kind
        let cwd: String
        let sessionID: String?
        let isSelected: Bool?
        let agent: Agent?
        let parentID: Tab.ID?
        let isTaskTerminal: Bool?
        let showsConversation: Bool?
    }

    func savedTabs() -> [SavedTab] {
        guard let data = UserDefaults.standard.data(forKey: "openTabs"), let decoded = try? JSONDecoder().decode([SavedTab].self, from: data) else { return [] }

        var seen = Set<UUID>()
        return decoded.filter { $0.id.map { seen.insert($0).inserted } ?? true }
    }

    func hostedTabs(of sessions: [LiveSession]) -> [String: Tab.ID] {
        let tabsByHostChild = Dictionary(hostChildren.map { ($0.value, $0.key) }) { first, _ in first }
        return Dictionary(sessions.compactMap { session in
            ProcessAncestry.ancestor(of: session.pid, in: Set(tabsByHostChild.keys)).flatMap { tabsByHostChild[$0] }.map { (session.sessionId, $0) }
        }) { first, _ in first }
    }

    func probeSavedHosts() async {
        await hostChildren.merge(probeHosts(of: savedTabs().compactMap(\.id))) { _, probed in probed }
        refreshLive()
    }

    func probeNewHosts() {
        let unknown = tabs.filter { $0.isHosted && $0.kind == .claude && hostChildren[$0.id] == nil }.map(\.id)
        guard !unknown.isEmpty, !isProbingHosts else { return }

        isProbingHosts = true
        Task {
            await hostChildren.merge(probeHosts(of: unknown)) { _, probed in probed }
            isProbingHosts = false
        }
    }

    private func probeHosts(of ids: [Tab.ID]) async -> [Tab.ID: Int32] {
        let sockets = ids.compactMap { id in hostSocket(of: id).map { (id, $0) } }
        let hosts = await withTaskGroup(of: (id: Tab.ID, child: Int32, build: String?)?.self) { group in
            for (id, socket) in sockets {
                group.addTask { SessionHost.probe(socketPath: socket).map { (id, $0.child, SessionHost.build(socketPath: socket)) } }
            }
            var hosts: [(id: Tab.ID, child: Int32, build: String?)] = []
            for await probed in group {
                if let probed { hosts.append(probed) }
            }
            return hosts
        }
        staleTabIDs.formUnion(hosts.filter { $0.build != Self.build }.map(\.id))
        return Dictionary(hosts.map { ($0.id, $0.child) }) { first, _ in first }
    }

    func hangUpHost(of id: UUID) {
        guard let socket = hostSocket(of: id) else { return }

        Task.detached { SessionHost.hangUp(socketPath: socket) }
    }
}
