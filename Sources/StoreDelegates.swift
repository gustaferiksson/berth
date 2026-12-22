import BerthCore
import BerthUI
import Foundation

struct TakenOverDelegate: Identifiable {
    let id: SidebarItem
    let title: String
    let harness: Harness
    let isWaiting: Bool
}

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
    func isDelegate(_ session: String?, tabID: Tab.ID? = nil) -> Bool {
        if let session, delegateSessionIDs.contains(session) { return handoffLinks[session] == nil }
        guard let tabID, delegateStates[tabID] != nil else { return false }

        return session.flatMap { handoffLinks[$0] } == nil
    }

    func takenOverDelegates(of parent: String) -> [TakenOverDelegate] {
        let sessions = takenOverSessionIDs.filter { parentLinks[$0] == parent }.sorted().compactMap { id -> TakenOverDelegate? in
            let row = rowState(of: .session(id))
            guard let session = row.session else { return nil }

            let isWaiting = if case .needsInput = row.live?.activity { true } else { false }
            return TakenOverDelegate(id: .session(id), title: session.title, harness: session.agent.harness, isWaiting: isWaiting)
        }
        let takenOver = delegateStates.filter { _, state in
            state.status == .takenOver && rowState(of: .tab(state.parentTab)).tab?.sessionID == parent
        }
        guard !takenOver.isEmpty else { return sessions }

        let unclaimed = tabs.compactMap { tab -> TakenOverDelegate? in
            guard tab.sessionID == nil, let state = takenOver[tab.id] else { return nil }

            return TakenOverDelegate(id: .tab(tab.id), title: state.title, harness: tab.agent.harness, isWaiting: false)
        }
        return sessions + unclaimed
    }

    func openTakenOver(_ item: SidebarItem) {
        if case let .session(id) = item {
            reveal(.agent(id))
        } else if case let .tab(id) = item {
            activate(.tab(id))
        }
    }

    func activeDelegates(of parent: Tab.ID) -> [(id: Tab.ID, title: String)] {
        delegateStates.filter { $0.value.parentTab == parent && delegateParent(of: $0.key) != nil }
            .sorted { $0.value.startedAt < $1.value.startedAt }
            .map { ($0.key, $0.value.title) }
    }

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

    var waitingDelegateCounts: [SidebarItem: Int] {
        guard !delegateSessionIDs.isEmpty || !delegateStates.isEmpty else { return [:] }

        let tabsByID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        let tabsBySession = Dictionary(tabs.compactMap { tab in tab.sessionID.map { ($0, tab) } }) { first, _ in first }
        func owner(session: String?, tab: Tab?) -> SidebarItem? {
            var session = session
            var tab = tab
            for _ in 0...DelegatePolicy.maxDepth {
                if !isDelegate(session, tabID: tab?.id) {
                    if let session, sessionsByID[session] != nil { return .session(session) }
                    return tab.map { .tab($0.id) } ?? session.map(SidebarItem.session)
                }
                if let parent = session.flatMap({ parentLinks[$0] }) {
                    session = parent
                    tab = tabsBySession[parent]
                } else {
                    guard let parentTab = tab.flatMap({ delegateStates[$0.id]?.parentTab }), let parent = tabsByID[parentTab] else { return nil }

                    tab = parent
                    session = parent.sessionID
                }
            }
            return nil
        }
        var counts: [SidebarItem: Int] = [:]
        for live in liveBySession.values {
            let tab = tabsBySession[live.sessionId]
            guard isDelegate(live.sessionId, tabID: tab?.id), case .needsInput = live.activity,
                  let parent = owner(session: live.sessionId, tab: tab) else { continue }

            counts[parent, default: 0] += 1
        }
        for (id, state) in delegateStates where state.status == .waiting {
            guard let tab = tabsByID[id], tab.sessionID == nil, isDelegate(nil, tabID: id),
                  let parent = owner(session: nil, tab: tab) else { continue }

            counts[parent, default: 0] += 1
        }
        return counts
    }
}
