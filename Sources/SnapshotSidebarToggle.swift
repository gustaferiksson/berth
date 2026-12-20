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
                if isTrailing, WindowColumns.isEnabled {
                    let controller = window.contentViewController.flatMap(windowSplitController)
                    if controller?.splitViewItems.last?.isCollapsed == isOpen { controller?.toggleSessions() }
                } else if isTrailing { defaults.set(isOpen, forKey: "showsTrailingSidebar") } else if isOpen { store.showReviewPane(.changes) } else { store.hideSessionPanel() }
                try? await Task.sleep(for: .seconds(1))

                let items = window.toolbar?.items ?? []
                let toggles = items.filter { $0.isVisible && ($0.toolTip?.contains("Sidebar") == true || $0.toolTip?.contains("Changes") == true) }
                let expected = WindowColumns.isEnabled ? (isTrailing || !store.showsSessionToolbar ? 2 : 1) : isTrailing || !store.showsSessionToolbar ? 1 : 0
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

@MainActor
private func windowSplitController(in controller: NSViewController) -> WindowSplitController? {
    func find(in view: NSView) -> WindowSplitController? {
        if let split = view as? NSSplitView, let controller = split.delegate as? WindowSplitController { return controller }
        return view.subviews.lazy.compactMap(find).first
    }
    return find(in: controller.view)
}
#endif
