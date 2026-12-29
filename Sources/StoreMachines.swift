import AppKit
import BerthCore
import GhosttyTerminal

extension Store {
    func applyLibrary(of connection: MachineConnection) {
        let name = connection.machine.name
        let known = Dictionary(summaries.filter { MachinePath.split($0.cwd)?.machine == name }.map { ($0.id, $0.branches) }) { first, _ in first }
        repositories.merge(connection.repositories.mapValues { Optional($0) }) { $1 }
        repositoryRoots.merge(connection.roots) { $1 }
        summaries = summaries.filter { connection.sessions[$0.id] == nil && known[$0.id] == nil } + connection.sessions.values
        for (id, marks) in connection.marks { setMarks(marks, of: id) }
        followTabs(of: connection)
        applyGroups()
        refreshLive()
        if let home = connection.home, !launcherFolders.contains(where: { $0.path == home }) { refreshLauncherFolders() }
        // A new session or branch also needs its task, issue and pull request.
        if known != connection.sessions.mapValues(\.branches) { refresh() }
    }

    private func followTabs(of connection: MachineConnection) {
        let listed = Dictionary(connection.tabs.map { ($0.id, $0) }) { first, _ in first }
        for index in tabs.indices {
            guard let remote = tabs[index].remote, remote.connection === connection else { continue }

            if remote.tabID == nil { remote.tabID = UUID(uuidString: remote.id).flatMap { listed[$0]?.id } ?? connection.tabs.first { $0.sessionID != nil && $0.sessionID == tabs[index].sessionID }?.id }
            guard let tab = remote.tabID.flatMap({ listed[$0] }) else { continue }

            if remote.title != tab.title { remote.title = tab.title }
            if tab.isShell, tabs[index].cwd != tab.folder { tabs[index].cwd = tab.folder }
            guard let sessionID = tab.sessionID, tabs[index].sessionID != sessionID else { continue }

            browser.rekey(from: BrowserModel.key(of: tabs[index]), to: sessionID)
            tabs[index].sessionID = sessionID
        }

        let followed = Set(tabs.compactMap { $0.remote?.tabID ?? $0.id })
        for tab in connection.tabs where tab.isShell && !followed.contains(tab.id) {
            let parent = tab.parentSessionID.flatMap { self.tab(forSession: $0)?.id }
            guard tab.parentSessionID == nil || parent != nil else { continue }

            let surface = connection.surface(for: tab.id.uuidString, title: tab.title)
            surface.tabID = tab.id
            tabs.append(remoteTab(id: tab.id, kind: .shell, cwd: tab.folder, parent: parent, surface: surface))
        }
        for tab in tabs where tab.kind == .shell && tab.remote?.connection === connection && tab.remote?.tabID.map({ listed[$0] == nil }) == true {
            close(tab.id, cause: .terminalExit)
        }
    }

    func openRemoteSession(_ agent: Agent, cwd: String, resuming sessionID: String?, checkout: NewSessionCheckout, pasting prompt: String?, options: LaunchOptions?, selectsTab: Bool) -> Tab.ID? {
        guard let connection = machines.connection(for: cwd) else { return nil }

        let id = UUID()
        if sessionID == nil {
            let chosen = options ?? LaunchChoice(agent: agent).options
            let place: RemoteCheckout? = switch checkout {
            case .main: .main
            case .worktree: .worktree
            case .preferred: UserDefaults.standard.bool(forKey: GeneralSettings.worktreeKey) ? .worktree : .main
            }
            connection.send(.terminalStart(RemoteTerminalStart(id: id, folder: MachinePath.split(cwd)?.path ?? cwd, agent: agent, checkout: place, prompt: prompt, model: chosen.model, effort: chosen.effort, startsInPlan: chosen.startsInPlan, trustsFolder: chosen.trustsFolder)))
        }
        var tab = remoteTab(id: id, kind: .claude, cwd: cwd, parent: nil, surface: connection.surface(for: sessionID ?? id.uuidString))
        tab.sessionID = sessionID
        tab.agent = agent
        tabs.append(tab)
        guard selectsTab else { return id }

        selectedTabID = id
        recentTabIDs = [id] + recentTabIDs.filter { $0 != id }
        return id
    }

    func openRemoteShell(cwd: String, command: String?, id: UUID, parent: Tab.ID?, taskTitle: String?) {
        guard let connection = machines.connection(for: cwd) else { return }

        let parentSession = tabs.first { $0.id == parent }?.sessionID
        connection.send(.terminalStart(RemoteTerminalStart(id: id, folder: MachinePath.split(cwd)?.path ?? cwd, parentSessionID: parentSession, command: command)))
        var tab = remoteTab(id: id, kind: .shell, cwd: cwd, parent: parent, surface: connection.surface(for: id.uuidString))
        tab.taskTitle = taskTitle
        tabs.append(tab)
        selectedTabID = id
    }

    private func remoteTab(id: UUID, kind: Tab.Kind, cwd: String, parent: Tab.ID?, surface: RemoteSurface) -> Tab {
        let terminal = TerminalViewState(controller: GhosttyConfig.controller)
        terminal.makePlatformView = { [weak terminal] in terminal?.attachedPlatformView ?? VisibleDropTerminalView(frame: .zero) }
        terminal.configuration = TerminalSurfaceOptions(backend: .inMemory(surface.session), resizeThrottleMilliseconds: 100)
        surface.terminal = terminal
        surface.onExit = { [weak self] in self?.close(id, cause: .terminalExit) }
        var tab = Tab(id: id, kind: kind, cwd: cwd, sessionID: nil, parentTabID: parent, terminal: terminal)
        tab.remote = surface
        return tab
    }
}
