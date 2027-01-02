import BerthCore
import Foundation

extension Store {
    func bindProjectSessions() {
        for index in folderProjects.indices {
            let project = folderProjects[index]
            guard let tab = tabs.first(where: { $0.id == project.tabID }), let session = tab.sessionID,
                  project.sessions.last != session else { continue }

            folderProjects[index].sessions.append(session)
        }
    }

    func projectNeedsInput(_ project: FolderProject) -> Bool {
        let live = project.sessions.last.flatMap { liveBySession[$0] }
        return live?.status == "waiting" || live?.turnError != nil || !projectDecisions(project).isEmpty
    }

    func isOrchestrator(_ tab: Tab.ID) -> Bool {
        localProjectsEnabled && folderProjects.contains { $0.tabID == tab }
    }

    func projectMembership(of tab: Tab) -> (index: Int, isOrchestrator: Bool)? {
        guard localProjectsEnabled else { return nil }

        for (depth, link) in delegationChain(of: tab).enumerated() {
            let index = folderProjects.firstIndex { project in
                link.tab != nil && link.tab == project.tabID || link.session.map(project.sessions.contains) == true
            }
            if let index { return (index, depth == 0 && (link.tab != nil && link.tab == folderProjects[index].tabID || link.session == folderProjects[index].sessions.last)) }
        }
        return nil
    }

    /// Opens the orchestrator's session when it isn't open. Nothing waits between the last check and the start, so two callers get the same tab.
    func orchestrator(for id: FolderProject.ID) async throws(ProjectFailure) -> Tab {
        while isRestoringTabs || !hasScanned { try? await Task.sleep(for: .milliseconds(100)) }
        if let known = folderProjects.first(where: { $0.id == id }), let session = known.sessions.last, tab(forSession: session) == nil {
            if sessionIndex(for: known.agent).url(ofSession: session) == nil {
                refresh()
                await waitForScan()
            }
            refreshLive()
            if orphanedSessionIDs.contains(session), let live = liveBySession[session] {
                guard live.activity == .idle, await end(orphan: live) else { throw ProjectFailure(message: "This orchestrator is still running without a terminal. Try again when it is done.") }
            }
        }

        guard localProjectsEnabled, let index = folderProjects.firstIndex(where: { $0.id == id }) else { throw ProjectFailure(message: "Project unavailable.") }

        let project = folderProjects[index]
        let last = project.sessions.last
        if let tab = tabs.first(where: { $0.id == project.tabID }) ?? last.flatMap(tab(forSession:)) { return tab }

        guard Self.isEnabled(project.agent) else { throw ProjectFailure(message: "Enable \(project.agent.name) in Settings to continue.") }
        guard UserDefaults.standard.bool(forKey: ControlService.enabledKey) else {
            throw ProjectFailure(message: BerthServer.isThisProcess ? "Agent Control is off. Run “defaults write dev.gustaf.berth controlEnabled -bool true” on that Mac and restart berth-server." : "Turn on Agent Control in Settings to continue.")
        }

        // swiftlint:disable:next blocking_io - small config file, read only when an Antigravity orchestrator is opened
        guard project.agent != .antigravity || ControlInstall.mcpCommand(in: try? Data(contentsOf: ControlInstaller.antigravityMCPFile)) != nil else {
            throw ProjectFailure(message: "Install the agent skill and hook in Settings > Agent Control to continue. Antigravity gets Berth’s tools with them.")
        }
        guard !isLockedElsewhere(last.flatMap { liveBySession[$0] }) else { throw ProjectFailure(message: "This orchestrator is running in another terminal.") }

        let resumed = last.flatMap { sessionIndex(for: project.agent).url(ofSession: $0) != nil || liveBySession[$0] != nil ? $0 : nil }
        if resumed == nil, last != nil { folderProjects[index].sessions.removeLast() }
        let folder = resumed.flatMap { sessionsByID[$0] }.map(resumeFolder) ?? project.folder
        guard let opened = openSession(project.agent, cwd: folder, resuming: resumed, checkout: .main, selectsTab: false, orchestrating: id), let tab = tabs.first(where: { $0.id == opened }) else {
            missingFolder = nil
            throw ProjectFailure(message: "There is no folder at \(folder).")
        }

        return tab
    }

    func projectTasks(_ project: FolderProject) -> [ProjectTask] {
        project.tasks.map { task in
            var task = task
            task.pullRequests = task.pullRequests?.map { reported in
                guard let known = PullRequestLink.parse(reported.url.absoluteString).flatMap({ linkedPullRequests[$0] }) else { return reported }

                return RemotePullRequest(number: known.number, state: known.state.rawValue, url: known.url, checks: known.checks?.rawValue)
            }
            return task
        }
    }

    func projectDecisions(_ project: FolderProject) -> [String] {
        guard project.decisions.isEmpty else { return project.decisions }

        return project.sessions.last.flatMap { liveBySession[$0]?.question }.map { [$0] } ?? []
    }

    func tellOrchestratorsAboutPullRequests() {
        guard localProjectsEnabled else { return }

        for project in folderProjects {
            let news = pullRequestNews(of: project.id)
            guard project.agent.harness.supports(.channelEvents), news.contains(where: { !project.hasSent($0) }),
                  projectsOpenedForNews[project.id] != news || tabs.contains(where: { $0.id == project.tabID }) else { continue }

            Task {
                guard let tab = try? await orchestrator(for: project.id) else { return }

                projectsOpenedForNews[project.id] = news
                control.endChannelWait(of: tab.id)
            }
        }
    }

    private func pullRequestNews(of id: FolderProject.ID, receivedIn entries: [RemoteEntry] = []) -> [PullRequestNews] {
        guard let index = folderProjects.firstIndex(where: { $0.id == id }) else { return [] }

        var project = folderProjects[index]
        let news = project.pullRequestNews(receivedIn: entries) { link in linkedPullRequests[link].map { ($0.state, $0.checks, $0.headRefOid) } }
        if project != folderProjects[index] { folderProjects[index] = project }
        return news
    }

    /// The news to send now to the orchestrator in this tab, which counts as told once its transcript shows it.
    func pullRequestMessage(for tab: Tab) async -> String? {
        guard localProjectsEnabled, let project = folderProjects.first(where: { $0.tabID == tab.id }), let session = tab.sessionID, hasStarted(session),
              !pullRequestNews(of: project.id).isEmpty else { return nil }

        let url = sessionIndex(for: tab.agent).url(ofSession: session)
        let read = tab.agent.harness.readTranscript
        let entries = await Task.detached { url.flatMap { read?($0, nil, [])?.entries } ?? [] }.value
        let now = Date.now
        let canRepeat = liveBySession[session]?.controlState == "idle"
        let news = pullRequestNews(of: project.id, receivedIn: entries)
        guard let index = folderProjects.firstIndex(where: { $0.id == project.id }) else { return nil }

        let due = news.filter { !folderProjects[index].hasSent($0, since: canRepeat ? now - 60 : .distantPast) }
        guard !due.isEmpty else { return nil }

        folderProjects[index].markSent(due, at: now)
        return PullRequestNews.message(due)
    }

    func refreshPullRequests(of project: FolderProject, toldInReply: Bool) async {
        let links = project.tasks.flatMap { $0.pullRequests ?? [] }.compactMap { PullRequestLink.parse($0.url.absoluteString) }
        let unsettled = Set(links.filter { [nil, .open, .draft].contains(linkedPullRequests[$0]?.state) })
        if !unsettled.isEmpty { await fetchPullRequests([], linked: unsettled) }
        let news = pullRequestNews(of: project.id)
        if toldInReply, let index = folderProjects.firstIndex(where: { $0.id == project.id }) { folderProjects[index].markTold(news) }
        tellOrchestratorsAboutPullRequests()
    }

    var projectPullRequests: [PullRequestLink] {
        guard localProjectsEnabled else { return [] }

        return folderProjects.flatMap(\.tasks).flatMap { $0.pullRequests ?? [] }.compactMap { PullRequestLink.parse($0.url.absoluteString) }
    }

    var remoteProjects: [RemoteProject]? {
        guard localProjectsEnabled else { return nil }

        return folderProjects.compactMap { project in
            guard project.agent.harness.supports(.remote), Self.isEnabled(project.agent) else { return nil }

            // Codex and Antigravity name a session at its first message, until then its tab stands for it.
            let session = tabs.first { $0.id == project.tabID }.map(BrowserModel.key) ?? project.sessions.last
            let live = session.flatMap { liveBySession[$0] }
            let waiting = live?.status == "waiting"
            let alerts = [live?.turnError, waiting ? live?.waitingFor ?? "Open the session to respond." : nil].compactMap(\.self)
            return RemoteProject(id: project.id, name: project.name, sessionID: session, decisions: alerts + projectDecisions(project), tasks: projectTasks(project), waiting: waiting, folder: project.folder, agent: project.agent.rawValue)
        }
    }
}
