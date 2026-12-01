#if DEBUG
import AppKit
import GhosttyTerminal

extension Snapshot {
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
