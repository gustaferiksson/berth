#if DEBUG
import AppKit

extension Snapshot {
    static func captureSidebarToggleProbe(store: Store, window: NSWindow) async -> Never {
        let defaults = UserDefaults.standard
        let isTrailing = defaults.string(forKey: "sidebarPosition") == SidebarPosition.right.rawValue
        var passed = true

        for scene in ["session", "shell"] {
            if scene == "shell" { store.openShell(cwd: FileManager.default.temporaryDirectory.path, id: UUID()) }
            try? await Task.sleep(for: .milliseconds(600))

            for step in ["open", "closed", "open", "closed"] {
                let isOpen = step == "open"
                if isTrailing { defaults.set(isOpen, forKey: "showsTrailingSidebar") } else if isOpen { store.showReviewPane(.changes) } else { store.hideSessionPanel() }
                try? await Task.sleep(for: .seconds(1))

                let items = window.toolbar?.visibleItems ?? []
                let toggles = items.filter { $0.toolTip?.contains("Sidebar") == true || $0.toolTip?.contains("Changes") == true }
                let expected = isTrailing || !store.showsSessionToolbar ? 1 : 0
                let stepPassed = toggles.count == expected
                passed = passed && stepPassed
                print("sidebar toggle probe \(isTrailing ? "right" : "left") \(scene) \(step) toggles \(toggles.map { $0.toolTip ?? "" }) expected \(expected) \(stepPassed ? "PASS" : "FAIL")")
            }
        }

        print("sidebar toggle probe summary \(passed ? "PASS" : "FAIL")")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }
}
#endif
