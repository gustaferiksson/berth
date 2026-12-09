#if DEBUG
import AppKit
import BerthCore
import GhosttyTerminal

extension Snapshot {
    static func prepareSessionTerminals(store: Store) {
        guard let sessions = fixtureSessions, let session = sessions.first else { return }

        let parent = openFixtureClaudeTab(session, in: store)
        store.openShell(cwd: session.cwd, parent: parent)
        store.openShell(cwd: session.cwd, parent: parent)
        store.openShell(cwd: session.cwd)
        if let plain = sessions.dropFirst().first { openFixtureClaudeTab(plain, in: store) }
        store.activate(.tab(parent))
        if UserDefaults.standard.bool(forKey: "snapshotSelectNestedTerminal"), let nested = store.tabs.first(where: { $0.parentTabID == parent }) { store.activate(.tab(nested.id)) }
    }

    @discardableResult
    private static func openFixtureClaudeTab(_ session: SessionSummary, in store: Store) -> Tab.ID {
        let id = UUID()
        store.openShell(cwd: session.cwd, id: id)
        store.tabs.replaceAll(store.tabs.map { $0.id == id ? Tab(id: id, kind: .claude, cwd: session.cwd, sessionID: session.id, terminal: $0.terminal) : $0 })
        return id
    }

    static func captureTerminalReach(store: Store) async {
        let owned = store.tabs.filter { $0.parentTabID != nil }
        let plain = store.terminals
        var failures = [String]()
        func check(_ name: String, _ passed: Bool) {
            print("reach \(name) \(passed ? "PASS" : "FAIL")")
            if !passed { failures.append(name) }
        }

        check("fixture has 2 owned and 1 plain terminal", owned.count == 2 && plain.count == 1)
        check("sidebar order lists no owned terminal", !store.sidebarOrderedTabs.contains { $0.parentTabID != nil })
        check("sidebar order lists the plain terminal", store.sidebarOrderedTabs.contains { $0.id == plain.first?.id })

        for tab in owned {
            store.activate(.tab(tab.id))
            try? await Task.sleep(for: .milliseconds(300))
            let name = tab.id.uuidString.prefix(4)
            check("activate \(name) shows it in the Terminal pane", store.sessionPane == .terminal && store.paneTerminal(of: tab.parentTabID ?? tab.id)?.id == tab.id)
            check("activate \(name) highlights its session row", store.selection == store.sessionTab?.sessionID.map(SidebarItem.session) && store.mainTabID == tab.parentTabID)
            check("activate \(name) keeps the surface visible", tab.terminal.isSurfaceVisible)
        }

        if let session = store.sessionTab {
            store.cycleTab(by: 1)
            check("cycling from an owned terminal moves to another top-level tab", store.mainTabID != session.id)
            store.activate(.tab(session.id))
            store.showTerminalPane()
            check("Toggle Terminal reaches an owned terminal", store.paneTerminal(of: session.id).map { store.selectedTabID == $0.id } == true)
        }

        print(failures.isEmpty ? "reach ALL PASS" : "reach FAILED \(failures)")
        exit(failures.isEmpty ? 0 : 1)
    }
}
#endif
