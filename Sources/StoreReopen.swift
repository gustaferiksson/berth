import BerthCore
import Foundation
import GhosttyTerminal

struct PendingReopen: Identifiable {
    let id = UUID()
    let tabs: [Tab.ID]
    let name: String?
    let stopping: [String]
}

extension Store {
    var staleTabs: [Tab] {
        staleTabIDs.isEmpty ? [] : tabs.filter { staleTabIDs.contains($0.id) }
    }

    var selectedStaleTabs: [Tab] {
        guard !staleTabIDs.isEmpty, let main = mainTabID else { return [] }

        return tabs.filter { staleTabIDs.contains($0.id) && ($0.id == main || $0.parentTabID == main) }
    }

    func reopenSelected() async {
        let name = tabs.first { $0.id == mainTabID }.map { $0.title(terminalTitle: $0.terminal.title, sessionTitle: sessionTitle(of: $0)) }
        await requestReopen(selectedStaleTabs, name: name)
    }

    func reopenAllStale() async {
        reopensAfterTurn.formUnion(staleTabs.filter(isMidTurn).map(\.id))
        await requestReopen(staleTabs.filter { !reopensAfterTurn.contains($0.id) }, name: nil)
    }

    func confirmReopen() {
        guard let pending = confirmingReopen else { return }

        confirmingReopen = nil
        Task { await reopen(pending.tabs) }
    }

    func reopenFinishedTurns() {
        guard !reopensAfterTurn.isEmpty else { return }

        let finished = tabs.filter { reopensAfterTurn.contains($0.id) && !isMidTurn($0) }.map(\.id)
        guard !finished.isEmpty else { return }

        reopensAfterTurn.subtract(finished)
        Task { await reopen(finished) }
    }

    private func isMidTurn(_ tab: Tab) -> Bool {
        tab.sessionID.flatMap { liveBySession[$0] }.map { ![LiveSession.Activity.idle, .shell].contains($0.activity) } ?? false
    }

    private func requestReopen(_ stale: [Tab], name: String?) async {
        guard !stale.isEmpty else { return }

        let agentWork = stale.flatMap { tab -> [String] in
            guard tab.kind == .claude, let sessionID = tab.sessionID else { return [] }

            let turn = isMidTurn(tab) ? ["\(tab.agent.name)’s current turn"] : []
            return turn + tasks(ofOpenSession: sessionID).filter { $0.status == .running }.map(\.title)
        }
        let shellSockets = stale.filter { $0.kind == .shell }.compactMap { hostSocket(of: $0.id) }
        let shellWork = await Task.detached {
            shellSockets.flatMap { socket in SessionHost.probe(socketPath: socket).map { ProcessAncestry.childNames(of: $0.child) } ?? [] }
        }.value
        let stopping = agentWork + shellWork
        guard stopping.isEmpty else {
            confirmingReopen = PendingReopen(tabs: stale.map(\.id), name: name, stopping: stopping)
            return
        }

        await reopen(stale.map(\.id))
    }

    private func reopen(_ ids: [Tab.ID]) async {
        let reopening = tabs.filter { ids.contains($0.id) && staleTabIDs.contains($0.id) }
        guard !reopening.isEmpty else { return }

        staleTabIDs.subtract(reopening.map(\.id))
        reopensAfterTurn.subtract(reopening.map(\.id))
        for tab in reopening { tab.terminal.onClose = nil }
        let sockets = reopening.compactMap { hostSocket(of: $0.id) }
        await Task.detached {
            for socket in sockets { SessionHost.hangUp(socketPath: socket) }
            for _ in 0..<50 where sockets.contains(where: { SessionHost.probe(socketPath: $0) != nil }) {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }.value
        refreshLive()

        for tab in reopening where tabs.contains(where: { $0.id == tab.id }) {
            hostChildren[tab.id] = nil
            if tab.kind == .shell {
                openShell(cwd: tab.folder, id: tab.id, parent: tab.parentTabID, taskTitle: tab.taskTitle)
                continue
            }

            let folder = tab.sessionID.flatMap { sessionsByID[$0] }.map(resumeFolder) ?? tab.cwd
            if openSession(tab.agent, cwd: folder, resuming: tab.sessionID, selectsTab: false, replacing: tab.id) == nil { close(tab.id) }
        }
    }
}
