import BerthCore

extension ControlService {
    func handleProject(_ request: ControlRequest, for caller: Tab.ID) async -> ControlResponse {
        guard let tab = browserSession(for: caller), let (index, isOrchestrator) = store.projectMembership(of: tab) else { return .failure("This session does not belong to a Berth project") }

        var project = store.folderProjects[index]
        do {
            switch request.operation {
            case .projectUpdateTask:
                guard let update = request.projectTask else { return .failure("Missing task") }

                try project.updateTask(update)
                store.folderProjects[index] = project
                await store.refreshPullRequests(of: project, toldInReply: isOrchestrator)
                let current = store.folderProjects.first { $0.id == project.id } ?? project
                return ControlResponse(projectTasks: store.projectTasks(current).map { task in
                    let pullRequests = task.pullRequests?.map { "\($0.url.absoluteString) (\($0.state.lowercased())\($0.checks.map { ", checks \($0)" } ?? ""))" }
                    return ControlProjectTask(key: task.id, status: task.state.rawValue, title: task.title, pullRequests: pullRequests)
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
