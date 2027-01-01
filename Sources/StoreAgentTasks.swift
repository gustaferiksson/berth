import BerthCore
import BerthUI
import Foundation

struct PendingUnload: Equatable, Identifiable {
    let tabs: [Tab.ID]
    let children: [Tab.ID]
    let childTitles: [String]

    var id: [Tab.ID] { tabs }
}

extension Store {
    func runningChildren(of parent: String) -> [String] {
        parentLinks.filter { $0.value == parent }.keys.sorted().filter { child in
            guard isDelegate(child) && !takenOverSessionIDs.contains(child) || handoffLinks[child] != nil, tab(forSession: child) != nil else { return false }

            let live = liveBySession[child]
            return live == nil || live?.activity == .working || isWaitingOnUser(live)
        }
    }

    func waitingChildCount(of parent: String, waitingDelegates: Int) -> Int {
        parentLinks.count { $0.value == parent && handoffLinks[$0.key] != nil && isWaitingOnUser(rowState(of: .session($0.key)).live) } + waitingDelegates
    }

    private func isWaitingOnUser(_ live: LiveSession?) -> Bool {
        guard case .needsYou = rowState(of: live) else { return false }

        return true
    }

    func delegationChain(of tab: Tab) -> [(tab: Tab.ID?, session: String?)] {
        var chain: [(tab: Tab.ID?, session: String?)] = [(tab.id, tab.sessionID)]
        if let claim = parentClaims[tab.id] { chain.append((claim.tab, claim.session)) }
        while chain.count <= DelegatePolicy.maxDepth + 1, let current = chain.last?.session, isDelegate(current) || handoffLinks[current] != nil, let parent = parentLinks[current] {
            chain.append((self.tab(forSession: parent)?.id, parent))
        }
        return chain
    }

    func sessionID(ofDelegate delegateID: String) -> String? {
        let matches = { (id: UUID) in id.uuidString.lowercased().hasPrefix(delegateID.lowercased()) }
        return tabs.first { matches($0.id) }?.sessionID ?? machines.connections.lazy.flatMap(\.tabs).first { matches($0.id) }?.sessionID
    }

    func sessionID(ofDelegate delegate: ControlDelegate, parent: String?) -> String? {
        if let session = sessionID(ofDelegate: delegate.delegateId) { return session }
        guard let parent, let title = delegate.title else { return nil }

        let children = parentLinks.keys.filter { parentLinks[$0] == parent && isDelegate($0) && sessionsByID[$0]?.title == title }
        return children.count == 1 ? children.first : nil
    }

    func stopChildren(of parent: String) {
        let children = runningChildren(of: parent).filter { liveBySession[$0] != nil }
        guard !children.isEmpty else { return }

        for child in children {
            stoppedChildren.insert(child)
            _ = interrupt(child)
        }
        control.saveDelegates()
    }

    func unload(_ ids: [Tab.ID]) {
        var queue = ids.compactMap { id in tabs.first { $0.id == id }?.sessionID }
        var children: [Tab.ID] = []
        while let parent = queue.popLast() {
            for child in runningChildren(of: parent) {
                guard let tab = tab(forSession: child), !ids.contains(tab.id), !children.contains(tab.id) else { continue }

                children.append(tab.id)
                queue.append(child)
            }
        }
        guard !children.isEmpty else {
            for id in ids { close(id) }
            return
        }

        confirmingUnload = PendingUnload(tabs: ids, children: children, childTitles: children.compactMap { id in tabs.first { $0.id == id }.flatMap { sessionTitle(of: $0) } })
    }

    func confirmUnload() {
        guard let pending = confirmingUnload else { return }

        confirmingUnload = nil
        for id in pending.children + pending.tabs { close(id) }
    }

    func updateAgentTasks(_ updated: TaskState) {
        if updated != tasks { tasks = updated }
        formTasks()
    }

    func setParentLink(child: String, parent: String) {
        parentLinks[child] = parent
        pendingChildJoins.insert(child)
    }

    func linkChildTab(_ id: Tab.ID, to parent: Tab) {
        guard let child = tabs.first(where: { $0.id == id }) else { return }

        if let childID = child.sessionID, let parentID = parent.sessionID {
            setParentLink(child: childID, parent: parentID)
            if isDelegate(childID, tabID: id), !delegateSessionIDs.contains(childID) {
                delegateSessionIDs.insert(childID)
                syncSidebarRows()
            }
        } else {
            parentClaims[id] = (parent.id, parent.sessionID)
        }
    }

    func resolveParentClaims() {
        guard !parentClaims.isEmpty else { return }

        for (id, claim) in parentClaims {
            guard let parent = claim.session ?? tabs.first(where: { $0.id == claim.tab })?.sessionID else { continue }
            guard let child = tabs.first(where: { $0.id == id })?.sessionID else {
                parentClaims[id] = (claim.tab, parent)
                continue
            }

            parentClaims[id] = nil
            setParentLink(child: child, parent: parent)
            if isDelegate(child, tabID: id), !delegateSessionIDs.contains(child) { delegateSessionIDs.insert(child) }
            if delegateStates[id]?.status == .takenOver { takenOverSessionIDs.insert(child) }
        }
    }

    func applyingPendingChildJoins(in visible: [SessionSummary]) -> TaskState {
        guard !pendingChildJoins.isEmpty else { return tasks }

        let byID = Dictionary(visible.map { ($0.id, $0) }) { first, _ in first }
        var updated = tasks
        for child in pendingChildJoins.sorted() {
            guard byID[child] != nil, let parent = parentLinks[child], let summary = byID[parent] else { continue }

            pendingChildJoins.remove(child)
            updated.joinParent(child: child, parent: parent, parentTitle: sessionsByID[parent]?.title ?? summary.title)
        }
        return updated
    }

    func refreshControlDrives() {
        controlDriveExpiry?.cancel()
        let now = Date.now
        let controlled = Set(tabs.lazy.map(\.id).filter { self.controlDrives.isControlled($0.uuidString, now: now) })
        for expired in controlledTabs.subtracting(controlled) { controlDrives.release(expired.uuidString) }
        if controlled != controlledTabs { controlledTabs = controlled }
        guard let expiry = controlDrives.nextExpiry(now: now) else {
            controlDriveExpiry = nil
            return
        }

        controlDriveExpiry = Task { [weak self] in
            guard await (try? Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow)))) != nil else { return }

            self?.refreshControlDrives()
        }
    }
}
