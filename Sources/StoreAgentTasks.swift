import BerthCore
import Foundation

extension Store {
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
