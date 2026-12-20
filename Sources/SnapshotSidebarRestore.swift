import AppKit
import SwiftUI

extension Binding<NavigationSplitViewVisibility> {
    func checkingEcho() -> Self {
        #if DEBUG
        Binding(get: { wrappedValue }, set: { value in
            wrappedValue = value
            if (value == .detailOnly) != (wrappedValue == .detailOnly) { Snapshot.staleColumnEchoes.append("set \(value) read \(wrappedValue)") }
        })
        #else
        self
        #endif
    }
}

#if DEBUG
extension Snapshot {
    @MainActor static var staleColumnEchoes: [String] = []

    static func captureSidebarRestore(store: Store, window: NSWindow) async -> Never {
        DispatchQueue.global().asyncAfter(deadline: .now() + 40) {
            print("sidebar restore FAIL hang: the main thread stopped answering")
            exit(1)
        }
        let defaults = UserDefaults.standard
        let position = defaults.string(forKey: "sidebarPosition") == SidebarPosition.right.rawValue ? "right" : "left"
        if defaults.bool(forKey: GeneralSettings.reviewKey) { store.showReviewPane(.changes) }
        try? await Task.sleep(for: .seconds(1))
        guard let split = window.contentView.flatMap(sidebarSplitController), let item = split.splitViewItems.first(where: { $0.behavior == .sidebar }) else { fail("sidebar restore: no sidebar split") }

        var passed = true
        func check(_ step: String, collapsed: Bool) async {
            try? await Task.sleep(for: .milliseconds(1500))
            let width = item.viewController.view.frame.width
            let stepPassed = item.isCollapsed == collapsed && (collapsed || width >= 220)
            passed = passed && stepPassed
            print("sidebar restore \(position) \(step) collapsed \(item.isCollapsed) width \(Int(width)) \(stepPassed ? "PASS" : "FAIL")")
        }

        print("sidebar restore \(position) start collapsed \(item.isCollapsed) pane \(store.shownPane?.rawValue ?? "none")")
        if defaults.bool(forKey: "snapshotSidebarRestoreCollapsed") {
            await check("launch collapsed", collapsed: true)
        } else {
            split.toggleSidebar(nil)
            await check("hide", collapsed: true)
        }
        for step in ["show", "hide", "show"] {
            split.toggleSidebar(nil)
            await check(step, collapsed: step == "hide")
        }

        let echoes = staleColumnEchoes
        passed = passed && echoes.isEmpty
        print("sidebar restore \(position) column getter after set \(echoes.isEmpty ? "PASS" : "FAIL \(echoes.prefix(3))")")
        print("sidebar restore summary \(passed ? "PASS" : "FAIL")")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }
}
#endif
