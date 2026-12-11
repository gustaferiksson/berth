#if DEBUG
import AppKit
import BerthCore
import SwiftUI

extension Snapshot {
    static let taskSelection = output != nil && UserDefaults.standard.bool(forKey: "snapshotTaskSelection")

    static func captureTaskSelection(store: Store, window: NSWindow) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
            print("task selection: FAIL timed out")
            exit(1)
        }
        try? await Task.sleep(for: .seconds(2))
        guard let task = store.sessionTasks.first(where: { $0.title == "Live Activity polish" }),
              let tab = task.sessions.lazy.compactMap({ store.tab(forSession: $0.id) }).first,
              let member = tab.sessionID
        else { fail("task selection needs -snapshotTasksFirst YES -groupingMode tasks with a task member open, tabs \(store.tabs.map { String(describing: $0.sessionID) })") }

        store.activate(.tab(tab.id))
        try? await Task.sleep(for: .milliseconds(500))

        let setCollapsedTasks = { (value: String) in
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["collapsedTasks"] = value
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        var failures = 0
        let check = { (phase: String, expected: SidebarItem) in
            let selected = SnapshotRowSelectionProbe.selected.filter(\.value).map(\.key)
            let passed = selected == [expected]
            failures += passed ? 0 : 1
            print("task selection \(phase) \(passed ? "PASS" : "FAIL"): selected rows \(selected), expected \(expected)")
            if let output, let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? png.write(to: output.deletingPathExtension().appendingPathExtension("\(phase.replacing(" ", with: "-")).png"))
            }
        }

        check("expanded", .session(member))
        setCollapsedTasks(task.id)
        try? await Task.sleep(for: .milliseconds(500))
        check("collapsed", .task(task.id))
        setCollapsedTasks("")
        try? await Task.sleep(for: .milliseconds(500))
        check("expanded again", .session(member))
        if let other = store.sidebarLayout.attentionIDs.first(where: { store.task(containing: $0) == nil }) {
            store.sidebarCursor = .session(other)
            try? await Task.sleep(for: .milliseconds(500))
            check("cursor", .session(other))
        }
        ProcessAncestry.hangUpDescendants()
        exit(failures == 0 ? 0 : 1)
    }
}

struct SnapshotRowSelectionProbe: ViewModifier {
    let item: SidebarItem
    let isSelected: Bool
    static var selected: [SidebarItem: Bool] = [:]

    func body(content: Content) -> some View {
        if Snapshot.taskSelection {
            content
                .onChange(of: isSelected, initial: true) { Self.selected[item] = isSelected }
                .onDisappear { Self.selected[item] = nil }
        } else {
            content
        }
    }
}
#endif
