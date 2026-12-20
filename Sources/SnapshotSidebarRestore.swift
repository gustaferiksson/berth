import AppKit
import SwiftUI

extension Binding {
    func checkingEcho(_ name: String, by key: @escaping (Value) -> some Equatable) -> Self {
        #if DEBUG
        Binding(get: { wrappedValue }, set: { value in
            wrappedValue = value
            if key(value) != key(wrappedValue) { Snapshot.staleBindingEchoes.append("\(name) set \(value) read \(wrappedValue)") }
        })
        #else
        self
        #endif
    }
}

#if DEBUG
extension Snapshot {
    @MainActor static var staleBindingEchoes: [String] = []

    static func watchMainThread(_ probe: String) {
        Thread.detachNewThread {
            let deadline = Date.now.addingTimeInterval(60)
            while Date.now < deadline {
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                guard answered.wait(timeout: .now() + 10) == .success else {
                    print("\(probe) FAIL hang: the main thread stopped answering for 10 s")
                    exit(1)
                }

                // swiftlint:disable:next blocking_sleep - the watchdog's own thread, which must not depend on the main thread
                Thread.sleep(forTimeInterval: 0.5)
            }
            print("\(probe) FAIL timeout: still running after 60 s")
            exit(1)
        }
    }

    static func captureSidebarRestore(store: Store, window: NSWindow) async -> Never {
        watchMainThread("sidebar restore")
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

        let echoes = staleBindingEchoes
        passed = passed && echoes.isEmpty
        print("sidebar restore \(position) column getter after set \(echoes.isEmpty ? "PASS" : "FAIL \(echoes.prefix(3))")")
        print("sidebar restore summary \(passed ? "PASS" : "FAIL")")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }

    static func capturePanelRestore(store: Store, window: NSWindow) async -> Never {
        watchMainThread("panel restore")
        let defaults = UserDefaults.standard
        let isTrailing = defaults.string(forKey: "sidebarPosition") == SidebarPosition.right.rawValue
        let position = isTrailing ? "right" : "left"
        let storedTrailingSidebar = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["showsTrailingSidebar"]
        try? await Task.sleep(for: .seconds(1))
        func splits(in view: NSView) -> [NSSplitViewController] {
            [(view as? NSSplitView)?.delegate as? NSSplitViewController].compactMap(\.self) + view.subviews.flatMap(splits)
        }
        let controllers = window.contentView.map(splits) ?? []
        guard let sidebar = controllers.lazy.flatMap(\.splitViewItems).first(where: { $0.behavior == .sidebar }),
              let split = controllers.first(where: { $0.splitViewItems.contains { $0.behavior == .inspector } }),
              let inspector = split.splitViewItems.first(where: { $0.behavior == .inspector })
        else { fail("panel restore: no sidebar and inspector items, splits \(controllers.map { $0.splitViewItems.map(\.behavior.rawValue) })") }

        let panel = isTrailing ? sidebar : inspector
        var passed = true
        func check(_ step: String, item: NSSplitViewItem, collapsed: Bool) async {
            try? await Task.sleep(for: .milliseconds(1500))
            let width = item.viewController.view.frame.width
            let stepPassed = item.isCollapsed == collapsed && (collapsed || width >= 220)
            passed = passed && stepPassed
            print("panel restore \(position) \(step) collapsed \(item.isCollapsed) width \(Int(width)) pane \(store.shownPane?.rawValue ?? "none") \(stepPassed ? "PASS" : "FAIL")")
        }

        let launchesHidden = !store.showsReviewPanel
        await check(launchesHidden ? "launch hidden" : "launch shown", item: panel, collapsed: launchesHidden)
        var inspectorCollapsed = inspector.isCollapsed
        for step in 1...4 {
            split.toggleInspector(nil)
            inspectorCollapsed.toggle()
            await check("inspector toggle \(step)", item: inspector, collapsed: inspectorCollapsed)
        }
        for step in 1...4 {
            let action = AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges
            action.perform(on: store)
            await check("\(action.title) \(step)", item: panel, collapsed: action == .hideChanges)
        }

        let echoes = staleBindingEchoes
        passed = passed && echoes.isEmpty
        print("panel restore \(position) bindings after set \(echoes.isEmpty ? "PASS" : "FAIL \(echoes.prefix(3))")")
        print("panel restore summary \(passed ? "PASS" : "FAIL")")
        defaults.set(storedTrailingSidebar, forKey: "showsTrailingSidebar")
        ProcessAncestry.hangUpDescendants()
        exit(passed ? 0 : 1)
    }
}
#endif
