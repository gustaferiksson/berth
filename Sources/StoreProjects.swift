import BerthCore
import Foundation

struct FolderProject: Identifiable, Codable {
    var id = UUID()
    let folder: String
    let agent: Agent
    var tabID: UUID?
    var sessions: [String] = []

    var name: String { URL(filePath: folder).lastPathComponent }
}

extension Store {
    func refreshProjectLogs() {
        guard persistsTabs, localProjectsEnabled else { return }

        for project in folderProjects {
            for session in project.sessions {
                let date = sessionsByID[session]?.lastActivity ?? .distantPast
                guard projectReadDates[session] != date, let url = sessionIndex(for: project.agent).url(ofSession: session) else { continue }

                projectReadDates[session] = date
                let previous = projectLogs[session] ?? ProjectLog()
                let read = Task.detached(priority: .utility) { previous.updating(from: url, agent: project.agent) }
                Task {
                    let updated = await read.value
                    guard projectReadDates[session] == date else { return }
                    guard let updated else {
                        projectReadDates[session] = nil
                        return
                    }

                    projectLogs[session] = updated
                    if projectPullRequests.contains(where: { linkedPullRequests[$0] == nil }) { refreshPullRequests() }
                }
            }
        }
    }

    func bindProjectSessions() {
        for index in folderProjects.indices {
            let project = folderProjects[index]
            guard let tab = tabs.first(where: { $0.id == project.tabID }), let session = tab.sessionID,
                  project.sessions.last != session else { continue }

            folderProjects[index].sessions.append(session)
        }
    }

    func projectNeedsInput(_ project: FolderProject) -> Bool {
        guard let session = project.sessions.last else { return false }

        let live = liveBySession[session]
        return live?.status == "waiting" || live?.turnError != nil || !projectDecisions(project).isEmpty
    }

    func projectDecisions(_ project: FolderProject) -> [String] {
        project.sessions.last.flatMap { projectLogs[$0]?.decisions } ?? []
    }

    func orchestrator(for project: FolderProject, initialMessage: String? = nil) -> Tab? {
        projectErrors[project.id] = nil
        guard Self.isEnabled(project.agent) else {
            projectErrors[project.id] = "Enable \(project.agent.name) in Settings to continue."
            return nil
        }

        if let tab = tabs.first(where: { $0.id == project.tabID }) { return tab }

        let id: UUID
        if let session = project.sessions.last {
            refreshLive()
            guard tab(forSession: session) != nil || !isLockedElsewhere(liveBySession[session]) else {
                projectErrors[project.id] = "This orchestrator is running in another terminal."
                return nil
            }
            guard let resumed = tab(forSession: session)?.id ?? openSession(project.agent, cwd: project.folder, resuming: session, selectsTab: false) else { return nil }

            id = resumed
        } else {
            guard let opened = openSession(project.agent, cwd: project.folder, checkout: .main, pasting: initialMessage, selectsTab: false) else { return nil }

            id = opened
        }
        guard let index = folderProjects.firstIndex(where: { $0.id == project.id }) else { return nil }

        folderProjects[index].tabID = id
        bindProjectSessions()
        return tabs.first { $0.id == id }
    }

    func projectTasks(_ project: FolderProject) -> [ProjectTask] {
        let tasks = project.sessions.flatMap { projectLogs[$0]?.tasks ?? [] }
        var seen = Set<String>()
        return tasks.reversed().filter { seen.insert($0.id).inserted }.reversed().map { task in
            var task = task
            task.pullRequests = task.pullRequests?.map { reported in
                guard let known = PullRequestLink.parse(reported.url.absoluteString).flatMap({ linkedPullRequests[$0] }) else { return reported }

                return RemotePullRequest(number: known.number, state: known.state.rawValue, url: known.url, checks: known.checks?.rawValue)
            }
            return task
        }
    }

    var projectPullRequests: [PullRequestLink] {
        guard localProjectsEnabled else { return [] }

        return folderProjects.flatMap(\.sessions).flatMap { projectLogs[$0]?.tasks ?? [] }.flatMap { $0.pullRequests ?? [] }.compactMap { PullRequestLink.parse($0.url.absoluteString) }
    }

    var remoteProjects: [RemoteProject]? {
        guard localProjectsEnabled else { return nil }

        return folderProjects.compactMap { project in
            guard project.agent.harness.supports(.remote), Self.isEnabled(project.agent) else { return nil }

            let session = project.sessions.last
            let live = session.flatMap { liveBySession[$0] }
            let waiting = live?.status == "waiting"
            let alerts = [live?.turnError, waiting ? live?.waitingFor ?? "Open the session to respond." : nil].compactMap(\.self)
            return RemoteProject(id: project.id, name: project.name, sessionID: session, decisions: alerts + projectDecisions(project), tasks: projectTasks(project), waiting: waiting, folder: project.folder, agent: project.agent.rawValue)
        }
    }

    func sendToProject(_ id: UUID, text: String) async -> String? {
        guard localProjectsEnabled, let project = folderProjects.first(where: { $0.id == id }) else { return "Project unavailable." }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 64_000, !text.contains("\0") else { return "Send a nonempty message under 64 KB." }
        guard sendingProjects.insert(id).inserted else { return "The previous message is still being sent." }

        defer { sendingProjects.remove(id) }
        let message = ProjectLog.message(text)
        let startsWithMessage = project.agent.harness.launchPromptVariable != nil && project.sessions.isEmpty && !tabs.contains { $0.id == project.tabID }
        guard let tab = orchestrator(for: project, initialMessage: startsWithMessage ? message : nil) else { return projectErrors[id] ?? "Couldn’t open the project folder." }

        if startsWithMessage { return nil }

        if case let .refused(reason) = await sendWhenReady(message, to: tab.id, waiting: 15) { return reason }

        return nil
    }
}
