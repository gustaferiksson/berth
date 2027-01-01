import BerthCore
import Foundation

/// A project in this Mac's list, its own or another Mac's.
enum ListedProject: Identifiable {
    case here(FolderProject)
    case elsewhere(RemoteProject, MachineConnection)

    var id: UUID {
        switch self {
        case let .here(project): project.id
        case let .elsewhere(project, _): project.id
        }
    }

    var name: String {
        switch self {
        case let .here(project): project.name
        case let .elsewhere(project, _): project.name
        }
    }

    var folder: String {
        switch self {
        case let .here(project): project.folder
        case let .elsewhere(project, connection): project.folder.map { MachinePath.display(MachinePath.wrapped($0, on: connection.machine.name)) } ?? "On \(connection.machine.name)"
        }
    }

    var agentName: String {
        switch self {
        case let .here(project): project.agent.name
        case let .elsewhere(project, _): project.agent.flatMap(Agent.init(rawValue:))?.name ?? "Orchestrator"
        }
    }

    var sessionID: String? {
        switch self {
        case let .here(project): project.sessions.last
        case let .elsewhere(project, _): project.sessionID
        }
    }

    var connection: MachineConnection? {
        if case let .elsewhere(_, connection) = self { connection } else { nil }
    }
}

struct ProjectFailure: Error {
    let message: String
}

extension Store {
    var listedProjects: [ListedProject] {
        // A project both Macs have, as after copying one Mac to the other, stays this Mac's.
        var listed = Set(folderProjects.map(\.id))
        return folderProjects.map(ListedProject.here) + machines.connections.flatMap { connection in
            connection.projects.filter { listed.insert($0.id).inserted }.map { ListedProject.elsewhere($0, connection) }
        }
    }

    func questions(of project: ListedProject) -> [String] {
        switch project {
        case let .here(project): projectDecisions(project)
        case let .elsewhere(project, _): project.decisions
        }
    }

    func tasks(of project: ListedProject) -> [ProjectTask] {
        switch project {
        case let .here(project): projectTasks(project)
        case let .elsewhere(project, _): project.tasks
        }
    }

    func needsInput(_ project: ListedProject) -> Bool {
        switch project {
        case let .here(project): projectNeedsInput(project)
        case let .elsewhere(project, connection): connection.state == .connected && (project.waiting || !project.decisions.isEmpty)
        }
    }

    func select(project id: ListedProject.ID) {
        multiSelection = []
        sidebarCursor = nil
        selectedProject = id
    }

    func open(_ project: ListedProject) {
        switch project {
        case let .here(project):
            if let tab = orchestrator(for: project) { activate(.tab(tab.id)) }

        case let .elsewhere(project, connection):
            guard let session = project.sessionID else { return }

            if sessionsByID[session] != nil {
                activate(.session(session))
            } else if let tab = tab(forSession: session) {
                activate(.tab(tab.id))
            } else if let folder = project.folder, let agent = project.agent.flatMap(Agent.init(rawValue:)) {
                // A session that still asks whether to trust the folder has no transcript, so it isn't listed yet.
                openSession(agent, cwd: MachinePath.wrapped(folder, on: connection.machine.name), resuming: session)
            }
        }
    }

    /// Returns why it was not sent.
    func send(_ text: String, to project: ListedProject) async -> String? {
        guard case let .elsewhere(project, connection) = project else { return await sendToProject(project.id, text: text) }
        guard sendingProjects.insert(project.id).inserted else { return "The previous message is still being sent." }

        defer { sendingProjects.remove(project.id) }
        return await connection.askAboutProject { .projectPrompt(project: project.id, request: $0, text: text) }
    }

    func createProject(in folder: String, agent: Agent) async -> Result<FolderProject.ID, ProjectFailure> {
        guard !projectsUnreadable else { return .failure(ProjectFailure(message: "The saved projects couldn’t be read.")) }
        guard MachineCall.isLocal(folder) else { return .failure(ProjectFailure(message: "Use a full path, such as ~/Repos.")) }

        let path = await Task.detached { assertingOffMain { URL(filePath: folder).resolvingSymlinksInPath().path } }.value
        guard await (try? MachineFiles.kinds(of: [path]))?.first?.isFolder == true else { return .failure(ProjectFailure(message: "There is no folder at \(folder).")) }

        if let project = folderProjects.first(where: { $0.folder == path }) { return .success(project.id) }

        let project = FolderProject(folder: path, agent: agent)
        folderProjects.append(project)
        return .success(project.id)
    }

    /// Returns why it was not removed.
    func remove(_ project: ListedProject) async -> String? {
        switch project {
        case let .here(project):
            guard !sendingProjects.contains(project.id) else { return "A message is still being sent." }

            folderProjects.removeAll { $0.id == project.id }
            for session in project.sessions {
                projectReadDates[session] = nil
                projectLogs[session] = nil
            }

        case let .elsewhere(project, connection):
            if let error = await connection.askAboutProject({ .removeProject(request: $0, project: project.id) }) { return error }
        }

        projectDrafts[project.id] = nil
        projectErrors[project.id] = nil
        if selectedProject == project.id { selectedProject = listedProjects.first?.id }
        return nil
    }
}
