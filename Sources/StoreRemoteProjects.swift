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

    func project(ofTab tab: Tab) -> ListedProject? {
        localProjectsEnabled ? listedProjects.first { orchestrates($0, in: tab) } : nil
    }

    func project(ofSession id: String) -> ListedProject? {
        localProjectsEnabled ? listedProjects.first { $0.sessionID == id } : nil
    }

    func tab(of project: ListedProject) -> Tab? {
        tabs.first { orchestrates(project, in: $0) }
    }

    private func orchestrates(_ project: ListedProject, in tab: Tab) -> Bool {
        switch project {
        case let .here(project): tab.remote == nil && (tab.id == project.tabID || tab.sessionID != nil && tab.sessionID == project.sessions.last)
        case let .elsewhere(project, connection): tab.remote?.connection === connection && project.sessionID != nil && [BrowserModel.key(of: tab), tab.remote?.tabID?.uuidString].contains(project.sessionID)
        }
    }

    func open(_ project: ListedProject) {
        let shown = selectedTabID
        Task {
            do throws(ProjectFailure) {
                switch project {
                case let .here(project):
                    let tab = try await orchestrator(for: project.id)
                    guard selectedTabID == shown else { return }

                    activate(tab.sessionID.map(SidebarItem.session) ?? .tab(tab.id))

                case let .elsewhere(project, connection): try await open(project, on: connection)
                }
            } catch {
                projectFailure = error.message
            }
        }
    }

    private func open(_ project: RemoteProject, on connection: MachineConnection) async throws(ProjectFailure) {
        if let tab = tab(of: .elsewhere(project, connection)) {
            activate(.tab(tab.id))
            return
        }
        let shown = selectedTabID
        if connection.opensProjects, let error = await connection.askAboutProject({ .openProject(request: $0, project: project.id) }) { throw ProjectFailure(message: error) }
        guard selectedTabID == shown else { return }

        let name = connection.machine.name
        guard let opened = connection.projects.first(where: { $0.id == project.id }), let session = opened.sessionID, let folder = opened.folder, let agent = opened.agent.flatMap(Agent.init(rawValue:)) else {
            throw ProjectFailure(message: connection.opensProjects ? "The project is no longer on \(name)." : "Update Berth on \(name) to open this project.")
        }

        // A session without a message has no transcript, so it isn't listed yet.
        if !activate(.session(session)) { openSession(agent, cwd: MachinePath.wrapped(folder, on: name), resuming: session) }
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
            folderProjects.removeAll { $0.id == project.id }

        case let .elsewhere(project, connection):
            if let error = await connection.askAboutProject({ .removeProject(request: $0, project: project.id) }) { return error }
        }

        return nil
    }
}
