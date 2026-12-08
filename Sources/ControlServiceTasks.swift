import BerthCore
import Foundation
import GhosttyTerminal

extension ControlService {
    func handleTask(_ request: ControlRequest, for caller: Tab.ID) -> ControlResponse {
        if request.operation == .taskList { return listTasks() }

        let taskID: String?
        if request.operation == .taskAdd || request.operation == .taskRename {
            guard let target = request.target else { return .failure("Missing task") }

            switch ControlReference.resolveTask(target, in: store.shownTasks, title: store.title(of:)) {
            case let .found(id): taskID = id
            case .unknown: return .failure("No task \(target)")
            case .ambiguous: return .failure("\(target) matches more than one task. Use its task id.")
            }
        } else {
            taskID = nil
        }

        let sessionIDs: [String]
        switch resolveTaskSessions(request, for: caller) {
        case let .success(ids): sessionIDs = ids
        case let .failure(error): return .failure(error.message)
        }

        var updated = store.tasks
        let response: ControlResponse
        switch (request.operation, taskID, request.text) {
        case let (.taskNew, _, name?):
            response = ControlResponse(text: updated.makeAgentTask(name: name, sessionIDs: sessionIDs))

        case let (.taskAdd, id?, _):
            updated.agentJoin(sessionIDs, to: id)
            response = ControlResponse()

        case (.taskRemove, _, _):
            for id in sessionIDs { updated.agentRemove(id) }
            response = ControlResponse()

        case let (.taskRename, id?, name?):
            updated.agentRename(id, to: name)
            response = ControlResponse()

        default: return .failure("Missing task name")
        }
        store.updateAgentTasks(updated)
        return response
    }

    private func listTasks() -> ControlResponse {
        let member = { (id: String, tab: Tab?) in
            let title = self.store.sessionsByID[id]?.title ?? tab.map { $0.title(terminalTitle: $0.terminal.title, sessionTitle: nil) } ?? id
            return ControlTaskSession(id: id, tab: tab.map { Self.shortID($0.id) }, title: title)
        }
        let tasks = store.shownTasks.map { task in
            ControlTask(id: task.id, name: store.title(of: task), sessions: task.sessionIDs.map { member($0, store.tab(forSession: $0)) })
        }
        let ungrouped = store.tabs.compactMap { tab -> ControlTaskSession? in
            guard tab.kind == .claude, let id = tab.sessionID, store.task(containing: id) == nil else { return nil }

            return member(id, tab)
        }
        return ControlResponse(tasks: tasks, ungrouped: ungrouped)
    }

    private func resolveTaskSessions(_ request: ControlRequest, for caller: Tab.ID) -> Result<[String], ControlTaskSessionError> {
        let references = request.sessions ?? []
        if references.isEmpty {
            guard request.operation == .taskAdd || request.operation == .taskRemove else { return .success([]) }
            guard let session = browserSession(for: caller) else { return .failure(.init(message: "The calling tab has no session. Pass a session id or tab id.")) }
            guard let id = session.sessionID else { return .failure(.init(message: "The calling session has no session id yet. Wait for its transcript or pass another session.")) }
            guard store.sessionsByID[id] != nil else { return .failure(.init(message: "The calling session is not listed yet. Wait for its transcript or pass another session.")) }

            return .success([id])
        }
        let open = store.tabs.compactMap { tab -> (sessionID: String, tabID: String?)? in
            guard tab.kind == .claude, let id = tab.sessionID else { return nil }

            return (id, tab.id.uuidString)
        }
        let sessions = open + store.sessionsByID.keys.map { ($0, nil) }
        var resolved: [String] = []
        for reference in references {
            switch ControlReference.resolveSession(reference, in: sessions) {
            case let .found(id):
                guard store.sessionsByID[id] != nil else { return .failure(.init(message: "Session \(reference) is not listed yet")) }

                if !resolved.contains(id) { resolved.append(id) }

            case .unknown: return .failure(.init(message: "No session \(reference)"))

            case .ambiguous: return .failure(.init(message: "\(reference) matches more than one session. Use its session id."))
            }
        }
        return .success(resolved)
    }
}

private struct ControlTaskSessionError: Error {
    let message: String
}
