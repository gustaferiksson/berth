import BerthCore

extension ControlService {
    func handleProject(_ request: ControlRequest, for caller: Tab.ID) -> ControlResponse {
        guard let tab = browserSession(for: caller), let (index, isOrchestrator) = store.projectMembership(of: tab) else { return .failure("This session does not belong to a Berth project") }

        var project = store.folderProjects[index]
        do {
            switch request.operation {
            case .projectUpdateTask:
                guard let update = request.projectTask else { return .failure("Missing task") }

                try project.updateTask(update)
                store.folderProjects[index] = project
                if store.projectPullRequests.contains(where: { store.linkedPullRequests[$0] == nil }) { store.refreshPullRequests() }
                return ControlResponse(projectTasks: project.tasks.map { task in
                    ControlProjectTask(key: task.id, status: task.state.rawValue, title: task.title, pullRequests: task.pullRequests?.map(\.url.absoluteString))
                })

            case .projectSetQuestions:
                guard isOrchestrator else { return .failure("Only the project's orchestrator can set its questions. Put yours in your reply and the orchestrator will raise it.") }
                guard let questions = request.questions else { return .failure("Missing questions") }

                try project.setQuestions(questions)
                store.folderProjects[index] = project
                return ControlResponse()

            default: return ControlResponse()
            }
        } catch {
            return .failure(error.message)
        }
    }
}
