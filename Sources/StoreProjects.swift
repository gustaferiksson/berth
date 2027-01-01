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
        return live?.status == "waiting" || live?.turnError != nil || projectLogs[session]?.decisions.isEmpty == false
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

    func sendToProject(_ id: UUID) async {
        guard let project = folderProjects.first(where: { $0.id == id }), let draft = projectDrafts[id],
              sendingProjects.insert(id).inserted else { return }

        defer { sendingProjects.remove(id) }
        let message = ProjectLog.message(draft)
        let startsWithMessage = project.agent.harness.launchPromptVariable != nil && project.sessions.isEmpty && !tabs.contains { $0.id == project.tabID }
        guard let tab = orchestrator(for: project, initialMessage: startsWithMessage ? message : nil) else { return }

        let result: InputOutcome = startsWithMessage ? .sent : await sendWhenReady(message, to: tab.id, waiting: 15)
        switch result {
        case .sent:
            if projectDrafts[id] == draft { projectDrafts[id] = nil }
        case let .refused(reason):
            projectErrors[id] = reason
        }
    }
}
