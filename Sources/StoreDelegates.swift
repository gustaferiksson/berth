import BerthCore
import Foundation

struct DelegateState: Equatable {
    let delegateID: String
    let parentTab: Tab.ID
    let agent: Agent
    let model: String?
    let title: String
    let startedAt: Date
    var status: DelegateStatus
    var pendingQuestion: String?
    var latestReply: String?
    var settledAt: Date?
}

extension Store {
    func delegateParent(of id: Tab.ID) -> Tab? {
        guard let state = delegateStates[id], state.status != .takenOver, control.delegates[id]?.isCancelled == false else { return nil }

        return tabs.first { $0.id == state.parentTab }
    }

    func openDelegate(_ tab: Tab.ID) {
        guard let session = tabs.first(where: { $0.id == tab })?.sessionID else {
            activate(.tab(tab))
            return
        }

        reveal(.agent(session))
    }

    func stopDelegate(_ id: Tab.ID) {
        guard delegateStates[id]?.status.isRunning == true, delegateParent(of: id) != nil else { return }

        Task { await control.cancelDelegate(id, note: DelegatePolicy.userStoppedNote) }
    }

    func setDelegate<Value: Equatable>(_ id: Tab.ID, _ keyPath: WritableKeyPath<DelegateState, Value>, to value: Value) {
        guard let state = delegateStates[id], state[keyPath: keyPath] != value else { return }

        delegateStates[id]?[keyPath: keyPath] = value
    }

    func stalledDelegateCount(of parent: String) -> Int {
        delegateStates.count { id, state in
            state.status == .waiting
                && tabs.first { $0.id == id }?.sessionID == nil
                && tabs.first { $0.id == state.parentTab }?.sessionID == parent
        }
    }
}
