import BerthCore
import Foundation

extension Store {
    func requestTabSave() {
        guard persistsTabs, !isTabSavePending else { return }

        isTabSavePending = true
        DispatchQueue.main.async { [weak self] in self?.saveOpenTabs() }
    }

    func requestSeenSave() {
        guard persistsTabs, !isSeenSavePending else { return }

        isSeenSavePending = true
        DispatchQueue.main.async { [weak self] in self?.saveSeenSessions() }
    }

    func saveSeenSessions() {
        guard persistsTabs else { return }

        isSeenSavePending = false
        UserDefaults.standard.set(seenAt, forKey: "seenSessions")
    }

    func saveOpenTabs() {
        guard persistsTabs else { return }

        isTabSavePending = false
        guard !isRestoringTabs else { return }

        let saved = tabs.filter { $0.remote == nil }.map { SavedTab(id: $0.id, kind: $0.kind, cwd: $0.folder, sessionID: $0.sessionID, isSelected: $0.id == selectedTabID, agent: $0.agent, parentID: $0.parentTabID, isTaskTerminal: $0.taskTitle == nil ? nil : true, showsConversation: isConversationEnabled && $0.kind == .claude ? conversationTabIDs.contains($0.id) : nil) }
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "openTabs")
        control.saveDelegates()
    }

    func prepareToQuit() {
        isTerminating = true
        saveOpenTabs()
        saveSeenSessions()
        flushDefaultsSaves()
        flushRepoStatus()
        if Snapshot.output == nil { localSimulator.shutDownBootedByBerth() }
        ProcessAncestry.hangUpDescendants()
    }

    func scheduleDefaultsSave(for key: String, _ value: @escaping () -> Any?) {
        guard persistsTabs else { return }

        pendingDefaultsSaves[key] = { UserDefaults.standard.set(value(), forKey: key) }
        scheduleDefaultsFlush()
    }

    func scheduleJSONDefaultsSave(for key: String, _ value: @escaping () -> some Encodable) {
        guard persistsTabs else { return }

        pendingDefaultsSaves[key] = {
            if let data = try? JSONEncoder().encode(value()) {
                UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: key)
            }
        }
        scheduleDefaultsFlush()
    }

    func flushDefaultsSaves() {
        defaultsSaveTask?.cancel()
        defaultsSaveTask = nil
        guard persistsTabs else {
            pendingDefaultsSaves.removeAll()
            return
        }

        let saves = pendingDefaultsSaves
        pendingDefaultsSaves.removeAll()
        for write in saves.values { write() }
    }

    private func scheduleDefaultsFlush() {
        guard defaultsSaveTask == nil else { return }

        defaultsSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }

            self?.flushDefaultsSaves()
        }
    }
}
