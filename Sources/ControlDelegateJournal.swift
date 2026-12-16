import BerthCore
import Foundation

struct DelegateWake: Codable {
    let id: UUID
    let child: Tab.ID
    let message: String
    let report: Int?
    var attemptedAt: Date?
}

struct DelegateJournal: Codable {
    static let key = "delegateJournal"

    let records: [Tab.ID: DelegateRecord]
    let wakes: [Tab.ID: [DelegateWake]]
    let stopped: Set<Tab.ID>
}

extension ControlService {
    func saveDelegates() {
        guard store.persistsTabs, didRestoreDelegates, !store.isRestoringTabs, UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }

        let hosted = Set(store.tabs.filter { $0.isHosted && $0.kind == .claude }.map(\.id))
        let tabs = Set(store.tabs.map(\.id))
        let records = delegates.filter { tabs.contains($0.key) && hosted.contains($0.value.parent) }
        let wakes = wakeQueues.filter { hosted.contains($0.key) && !$0.value.isEmpty }
        let defaults = UserDefaults.standard
        guard !records.isEmpty || !wakes.isEmpty else {
            if defaults.object(forKey: DelegateJournal.key) != nil { defaults.removeObject(forKey: DelegateJournal.key) }
            return
        }

        let stopped = Set(store.tabs.compactMap { tab in
            tab.sessionID.map(store.stoppedChildren.contains) == true && records[tab.id] != nil ? tab.id : nil
        })
        let journal = DelegateJournal(records: records, wakes: wakes, stopped: stopped)
        if let data = try? JSONEncoder().encode(journal) { defaults.set(data, forKey: DelegateJournal.key) }
    }

    func savedDelegates() -> DelegateJournal? {
        guard store.persistsTabs, UserDefaults.standard.bool(forKey: Self.enabledKey),
              let data = UserDefaults.standard.data(forKey: DelegateJournal.key) else { return nil }

        return try? JSONDecoder().decode(DelegateJournal.self, from: data)
    }

    func restoreDelegates(_ journal: DelegateJournal?, from saved: [Store.SavedTab]) {
        guard store.persistsTabs, !didRestoreDelegates else { return }

        didRestoreDelegates = true
        guard let journal else { return }

        let hosted = Dictionary(uniqueKeysWithValues: store.tabs.filter { $0.isHosted && $0.kind == .claude }.map { ($0.id, $0) })
        wakeQueues = journal.wakes.filter { hosted[$0.key] != nil }
        for (id, record) in journal.records {
            guard let parent = hosted[record.parent] else {
                if let session = hosted[id]?.sessionID ?? saved.first(where: { $0.id == id })?.sessionID {
                    store.parentLinks[session] = nil
                    store.delegateSessionIDs.remove(session)
                }
                continue
            }
            guard let child = hosted[id] else {
                if !record.isCancelled, record.lastStatus != .takenOver, !journal.stopped.contains(id),
                   record.lastStatus.isRunning || record.reportedStatus != record.lastStatus {
                    let result = ControlDelegate(delegateId: Self.shortID(id), status: .failed, harness: record.agent.rawValue, title: record.title, summary: record.lastSummary, note: "The delegate’s hosted tab did not survive the Berth restart.")
                    enqueue(result, from: id, to: parent.id)
                }
                continue
            }

            delegates[id] = record
            if record.isCancelled {
                store.close(id, stopsTask: true)
                if let session = child.sessionID { store.archiveKeepingTab(session) }
                continue
            }

            restorePresentation(of: id, record: record)
            guard record.lastStatus != .takenOver else { continue }

            openedBy[id] = parent.id
            if child.sessionID.flatMap({ store.parentLinks[$0] }) == nil || parent.sessionID == nil { store.linkChildTab(id, to: parent) }
            if journal.stopped.contains(id), let session = child.sessionID { store.stoppedChildren.insert(session) }
            deliverInitialPrompt(to: id)
            watch(id)
        }
        for parent in wakeQueues.keys { watchWakes(to: parent) }
        store.refresh()
    }

    func restorePresentation(of id: Tab.ID, record: DelegateRecord) {
        store.delegateStates[id] = DelegateState(
            delegateID: Self.shortID(id), parentTab: record.parent, agent: record.agent, model: record.model,
            title: record.title ?? "Delegate", startedAt: record.startedAt, status: record.lastStatus,
            latestReply: record.lastSummary, settledAt: record.settledAt
        )
    }
}
