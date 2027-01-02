import AppKit
import BerthCore
import GhosttyTerminal

extension Store {
    func apply(_ library: RemoteLibrary, of connection: MachineConnection) {
        // Before the library's marks replace what was just changed here.
        machines.shareMarks()
        connection.take(library)

        // A session both Macs have, as after copying one Mac to the other, stays this Mac's.
        let localIDs = Set(summaries.lazy.filter { !MachinePath.isElsewhere($0.cwd) }.map(\.id))
        connection.sessions = connection.sessions.filter { !localIDs.contains($0.key) }
        connection.live.removeAll { localIDs.contains($0.sessionId) }
        // Of a session two other Macs have, the copy used last is shown.
        for other in machines.connections where other !== connection {
            for (id, session) in connection.sessions {
                guard let copy = other.sessions[id] else { continue }

                let older = (copy.lastActivity, other.machine.name) > (session.lastActivity, connection.machine.name) ? connection : other
                older.sessions[id] = nil
                older.marks[id] = nil
                older.live.removeAll { $0.sessionId == id }
            }
        }
        // Marks of a session that isn't listed here are dropped here, which must not reach the other Mac.
        let visibleIDs = Set(grouping.visible(Array(connection.sessions.values)).map(\.id))
        connection.marks = connection.marks.filter { visibleIDs.contains($0.key) }

        let name = connection.machine.name
        let known = Dictionary(summaries.filter { MachinePath.split($0.cwd)?.machine == name }.map { ($0.id, $0.branches) }) { first, _ in first }
        repositories.merge(connection.repositories.mapValues { Optional($0) }) { $1 }
        repositoryRoots.merge(connection.roots) { $1 }
        RepositoryRoot.remember(folders(of: connection))
        let others = summaries.filter { known[$0.id] == nil && connection.sessions[$0.id] == nil }
        summaries = others + rememberingPullRequests(in: Array(connection.sessions.values), continued: [:], listed: Set(others.map(\.id)).union(connection.sessions.keys))
        followTabs(of: connection)
        if let links = library.links { follow(links, of: connection) }
        applyGroups()
        refreshLive()
        setMarks(connection.marks)
        if let home = connection.home, !launcherFolders.contains(where: { $0.path == home }) { refreshLauncherFolders() }
        if sessionTab?.remote?.connection === connection { refreshEditedRepositories() }
        // A new session or branch also needs its task, issue and pull request.
        if known != connection.sessions.mapValues(\.branches) { refresh() }
    }

    private func follow(_ links: [String: SessionLink], of connection: MachineConnection) {
        for id in delegateSessionIDs where connection.sessions[id] != nil && links[id]?.isDelegate != true {
            parentLinks[id] = nil
            delegateSessionIDs.remove(id)
        }
        for (id, link) in links where connection.sessions[id] != nil {
            if let parent = link.parent, parentLinks[id] != parent { setParentLink(child: id, parent: parent) }
            if link.isDelegate, !delegateSessionIDs.contains(id) { delegateSessionIDs.insert(id) }
            if link.isTakenOver, !takenOverSessionIDs.contains(id) { takenOverSessionIDs.insert(id) }
            if let handoff = link.handoff, handoffLinks[id] != handoff { handoffLinks[id] = handoff }
        }
        if !pendingChildJoins.isEmpty { formTasks() }
    }

    private func folders(of connection: MachineConnection) -> [String: (root: String, mainCheckout: String?)] {
        var folders: [String: (root: String, mainCheckout: String?)] = connection.roots.mapValues { ($0, nil) }
        for session in connection.sessions.values where session.cwd != session.checkout {
            guard let main = connection.roots[session.checkout], session.checkout.hasPrefix(main) else { continue }

            let root = String(session.cwd.dropLast(session.checkout.count - main.count))
            folders[session.cwd] = (root, main)
            folders[root] = (root, main)
        }
        return folders
    }

    func show(_ requests: [RemoteAccessRequest], of connection: MachineConnection) {
        for access in [browser.access, localSimulator.access] {
            let shown = requests.filter { ($0.subject == .browser) == (access.subject == .browser) }.compactMap { request -> BrowserAccess.Request? in
                guard let id = UUID(uuidString: request.id) else { return nil }

                let folder = MachinePath.wrapped(request.folder, on: connection.machine.name)
                return BrowserAccess.Request(id: id, key: request.sessionID ?? "", title: request.title, session: request.sessionID.flatMap { connection.sessions[$0] }, folder: folder, url: request.url) { [weak connection] decision in
                    connection?.send(RemoteClientMessage.accessDecision(id: request.id, isAllowed: decision == .allowed))
                }
            }
            access.show(shown, from: connection.machine.name)
        }
    }

    private func followTabs(of connection: MachineConnection) {
        let listed = Dictionary(connection.tabs.map { ($0.id, $0) }) { first, _ in first }
        for index in tabs.indices {
            guard let remote = tabs[index].remote, remote.connection === connection else { continue }

            if remote.tabID == nil { remote.tabID = UUID(uuidString: remote.id).flatMap { listed[$0]?.id } ?? connection.tabs.first { $0.sessionID != nil && $0.sessionID == tabs[index].sessionID }?.id }
            guard let tab = remote.tabID.flatMap({ listed[$0] }) else { continue }

            if remote.title != tab.title { remote.title = tab.title }
            if tab.isShell, tabs[index].cwd != tab.folder { tabs[index].cwd = tab.folder }
            guard let sessionID = tab.sessionID, tabs[index].sessionID != sessionID, tabs[index].cleared?.sessionID != sessionID else { continue }

            rekey(from: BrowserModel.key(of: tabs[index]), to: sessionID)
            tabs[index].sessionID = sessionID
            finishClaim(of: tabs[index].id, session: sessionID)
        }

        let followed = Set(tabs.compactMap { $0.remote?.tabID ?? $0.id })
        for tab in connection.tabs where tab.isShell && !followed.contains(tab.id) {
            let parent = tab.parentSessionID.flatMap { self.tab(forSession: $0)?.id }
            guard tab.parentSessionID == nil || parent != nil else { continue }

            let surface = RemoteSurface(id: tab.id.uuidString, title: tab.title, connection: connection)
            surface.tabID = tab.id
            tabs.append(remoteTab(id: tab.id, kind: .shell, cwd: tab.folder, parent: parent, surface: surface))
        }
        for tab in tabs where tab.remote?.connection === connection && tab.remote?.tabID.map({ listed[$0] == nil }) == true {
            close(tab.id, cause: .terminalExit)
        }
    }

    func openRemoteSession(_ agent: Agent, cwd: String, resuming sessionID: String?, checkout: NewSessionCheckout, pasting prompt: String?, options: LaunchOptions?, selectsTab: Bool) -> Tab.ID? {
        guard let connection = machines.connection(for: cwd) else { return nil }

        // A tab there whose session has no id yet goes by its own.
        let unclaimed = sessionID.flatMap { key in UUID(uuidString: key).flatMap { $0.uuidString == key ? $0 : nil } }
        let id = unclaimed ?? UUID()
        if connection.answersCalls { applyConversationView(to: id, agent: agent, saved: nil) }
        let draft = sessionID == nil && conversationTabIDs.contains(id) && agent.harness.launchPromptVariable == nil ? prompt : nil
        let chosen = options ?? LaunchChoice(agent: agent, on: connection).options
        let place: RemoteCheckout = switch checkout {
        case .main: .main
        case .worktree: .worktree
        case .preferred: connection.launchOptions?.startsInWorktree ?? UserDefaults.standard.bool(forKey: GeneralSettings.worktreeKey) ? .worktree : .main
        }
        let start: RemoteTerminalStart? = if sessionID == nil || prompt != nil {
            RemoteTerminalStart(id: id, folder: MachinePath.split(cwd)?.path ?? cwd, agent: agent, checkout: place, prompt: draft == nil ? prompt : nil, model: chosen.model, effort: chosen.effort, startsInPlan: chosen.startsInPlan, trustsFolder: chosen.trustsFolder, sessionID: sessionID)
        } else {
            nil
        }
        var tab = remoteTab(id: id, kind: .claude, cwd: cwd, parent: nil, surface: RemoteSurface(id: sessionID ?? id.uuidString, starting: start, connection: connection))
        tab.sessionID = unclaimed == nil ? sessionID : nil
        tab.agent = agent
        tabs.append(tab)
        if let draft { draftPrompt(draft, in: id) }
        guard selectsTab else { return id }

        selectedTabID = id
        recentTabIDs = [id] + recentTabIDs.filter { $0 != id }
        if let url = pendingIncomingURL {
            pendingIncomingURL = nil
            openIncomingURL(url)
        }
        return id
    }

    func openRemoteShell(cwd: String, command: String?, id: UUID, parent: Tab.ID?, taskTitle: String?) {
        guard let connection = machines.connection(for: cwd) else { return }

        let parentSession = tabs.first { $0.id == parent }?.sessionID
        let start = RemoteTerminalStart(id: id, folder: MachinePath.split(cwd)?.path ?? cwd, parentSessionID: parentSession, command: command)
        var tab = remoteTab(id: id, kind: .shell, cwd: cwd, parent: parent, surface: RemoteSurface(id: id.uuidString, starting: start, connection: connection))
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
