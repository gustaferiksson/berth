import BerthCore
import Foundation

extension Store {
    func taskSession(_ session: SessionSummary) -> TaskSession {
        if let memo = taskSessionMemo[session.id], memo.inputs == taskSessionInputs, memo.summary == session { return memo.value }

        let value = computeTaskSession(session)
        if taskSessionMemo[session.id]?.value != value { taskSessionsVersion += 1 }
        taskSessionMemo[session.id] = (session, taskSessionInputs, value)
        return value
    }

    private func computeTaskSession(_ session: SessionSummary) -> TaskSession {
        let root = repositoryRoots[session.checkout]
        let repository = root.flatMap { repositories[$0] ?? nil }?.lowercased() ?? root
        let looked = pullRequestBranches(of: session).lazy.compactMap { branch in (self.pullRequest(on: branch, of: session.id) ?? nil).map { (repository: branch.repository, pullRequest: $0) } }.first { $0.pullRequest.state != .closed }
        let link = looked.map { PullRequestLink(repository: $0.repository, number: $0.pullRequest.number) }
        let links = session.pullRequests + (link.flatMap { session.pullRequests.contains($0) ? nil : [$0] } ?? [])
        return TaskSession(
            id: session.id,
            lastPrompt: session.lastPrompt,
            repository: repository,
            repositories: Set([repository].compactMap(\.self) + links.map { $0.repository.lowercased() }),
            typedIssues: session.issueRefs + verifiedShortIssues(of: session),
            closingIssues: looked?.pullRequest.closingIssues.map(\.ref) ?? [],
            pullRequests: links,
            issuePullRequests: relatedPullRequests(of: session),
            branches: session.branches
        )
    }

    func renameTask(_ id: String, to name: String) {
        tasks.rename(id, to: name)
        formTasks()
    }

    func removeFromTask(_ sessionID: String) {
        guard let task = task(containing: sessionID) else { return }

        tasks.remove(sessionID, from: task.id)
        formTasks()
    }

    func openSessionIDs(inTask id: String) -> [String] {
        (tasks.tasks.first { $0.id == id }?.sessionIDs ?? []).filter { sessionID in activeSessions.contains { $0.id == sessionID } }
    }

    func markTaskDone(_ id: String) {
        for sessionID in openSessionIDs(inTask: id) { archive(sessionID) }
    }

    func markTaskNotDone(containing sessionID: String) {
        for id in task(containing: sessionID)?.sessionIDs ?? [] where archivedSessions.contains(where: { $0.id == id }) { unarchive(id) }
    }

    func deleteTask(_ id: String) {
        guard let task = tasks.tasks.first(where: { $0.id == id }) else { return }

        let keys = Set(summaries.filter { task.sessionIDs.contains($0.id) }.flatMap { taskSession($0).keys })
        tasks.delete(id, dismissing: keys)
        formTasks()
    }

    func accept(_ suggestion: TaskSuggestion) {
        if let taskID = suggestion.taskID {
            tasks.join(suggestion.sessionIDs, to: taskID)
        } else {
            tasks.makeTask(suggestion.sessionIDs, origin: .auto)
        }
        formTasks()
    }

    func dismiss(_ suggestion: TaskSuggestion) {
        tasks.dismissed.insert(suggestion.key)
        formTasks()
    }

    func newTask(from sessionIDs: [String]) {
        tasks.makeTask(sessionIDs, origin: .local)
        formTasks()
    }
}
