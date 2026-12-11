#if DEBUG
import AppKit
import BerthCore
import SwiftUI

extension Snapshot {
    static let taskExpandHover = output != nil && UserDefaults.standard.bool(forKey: "snapshotTaskExpandHover")

    static func captureTaskExpandHover(store: Store, window: NSWindow) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
            print("task hover: FAIL timed out")
            exit(1)
        }
        try? await Task.sleep(for: .seconds(2))
        guard let view = window.contentView, let task = store.sessionTasks.first(where: { $0.title == "Live Activity polish" }),
              let header = SnapshotRowHighlightProbe.frames[task.title]
        else { fail("task hover needs -snapshotTasksFirst YES -groupingMode tasks with the task expanded") }

        let pointer = SyntheticPointer(window: window, view: view)
        let frames = { SnapshotRowHighlightProbe.frames }
        let highlighted = { frames().keys.filter { SnapshotRowHighlightProbe.highlights[$0] == true }.sorted() }
        let expandedRows = frames().keys
        let setCollapsedTasks = { (value: String) in
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["collapsedTasks"] = value
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        let park = { (row: String, point: CGPoint) async in
            pointer.move(pointer.windowPoint(point.x - 60, point.y))
            try? await Task.sleep(for: .milliseconds(100))
            pointer.move(pointer.windowPoint(point.x, point.y))
            try? await Task.sleep(for: .milliseconds(200))
            guard SnapshotRowHighlightProbe.highlights[row] == true else { print("task hover: not delivered, the parked pointer never highlighted \(row)"); exit(2) }
        }
        let report = { (phase: String, point: CGPoint) -> Bool in
            let stale = highlighted().filter { !(frames()[$0]?.contains(point) ?? false) }
            print("task hover \(phase): highlighted \(highlighted()), under the pointer \(frames().filter { $0.value.contains(point) }.keys.sorted())")
            print("task hover \(phase): no highlight on a row away from the still pointer \(stale.isEmpty ? "PASS" : "FAIL (stale \(stale))")")
            return stale.isEmpty
        }

        setCollapsedTasks(task.id)
        try? await Task.sleep(for: .milliseconds(500))
        let children = expandedRows.filter { frames()[$0] == nil }.sorted { (frames()[$0]?.minY ?? 0) < (frames()[$1]?.minY ?? 0) }
        guard !children.isEmpty else { print("task hover: not delivered, the task did not collapse"); exit(2) }

        let headerPoint = CGPoint(x: header.minX + 40, y: header.midY)
        await park(task.title, headerPoint)
        let parkedCell = pointer.cell
        setCollapsedTasks("")
        var cellsUnderPointer = 0
        for _ in 0..<30 {
            cellsUnderPointer = max(cellsUnderPointer, pointer.cells(under: pointer.windowPoint(headerPoint.x, headerPoint.y)).count { $0 !== parkedCell })
            try? await Task.sleep(for: .milliseconds(16))
        }
        guard children.allSatisfy({ frames()[$0] != nil }) else { print("task hover: not delivered, the task did not expand"); exit(2) }

        print("task hover expand: \(cellsUnderPointer == 0 ? "no" : "another") cell came under the parked pointer while the children were inserted")
        let expanded = report("expand", headerPoint) && SnapshotRowHighlightProbe.highlights[task.title] == true

        guard let clip = parkedCell?.enclosingScrollView?.contentView else { fail("no scroll view around the sidebar rows") }

        let origin = clip.bounds.origin
        clip.scroll(to: NSPoint(x: origin.x, y: origin.y + 6))
        try? await Task.sleep(for: .milliseconds(300))
        let nudgedHeader = frames()[task.title] ?? header
        guard nudgedHeader.minY != header.minY else { print("task hover: not delivered, the sidebar list did not scroll"); exit(2) }

        let nudged = SnapshotRowHighlightProbe.highlights[task.title] == true
        print("task hover nudge: header moved from \(header.minY) to \(nudgedHeader.minY) and still covers the pointer, still highlighted \(nudged ? "PASS" : "FAIL")")
        clip.scroll(to: origin)
        try? await Task.sleep(for: .milliseconds(300))

        guard let first = children.min(by: { (frames()[$0]?.minY ?? 0) < (frames()[$1]?.minY ?? 0) }), let child = frames()[first] else { fail("no geometry for the first child row") }

        SnapshotRowHighlightProbe.evaluations = [:]
        pointer.move(pointer.windowPoint(child.minX + 40, child.midY))
        try? await Task.sleep(for: .milliseconds(300))
        let evaluated = SnapshotRowHighlightProbe.evaluations.keys.sorted()
        let handedOver = highlighted() == [first] && Set(evaluated) == [task.title, first]
        print("task hover: moving from the header to the first child evaluated \(evaluated), highlighted \(highlighted()) \(handedOver ? "PASS" : "FAIL")")

        let lastChild = children.compactMap { frames()[$0] }.map(\.maxY).max() ?? child.maxY
        guard let below = frames().filter({ $0.value.minY >= lastChild }).min(by: { $0.value.minY < $1.value.minY }) else { fail("no row below the task") }

        let belowPoint = CGPoint(x: below.value.minX + 40, y: below.value.midY)
        await park(below.key, belowPoint)
        setCollapsedTasks(task.id)
        try? await Task.sleep(for: .milliseconds(500))
        print("task hover shift: \(below.key) moved from \(below.value.minY) to \(frames()[below.key]?.minY ?? -1) under the still pointer")
        let shifted = report("shift", belowPoint)

        setCollapsedTasks("")
        try? await Task.sleep(for: .milliseconds(500))
        await park(task.title, headerPoint)
        let childCell = pointer.cells(under: pointer.windowPoint(child.minX + 40, child.midY)).first
        pointer.send(.mouseEntered, at: pointer.windowPoint(headerPoint.x, headerPoint.y), to: childCell)
        try? await Task.sleep(for: .milliseconds(500))
        let injected = report("injected", headerPoint) && SnapshotRowHighlightProbe.highlights[task.title] == true

        ProcessAncestry.hangUpDescendants()
        exit(expanded && injected && handedOver && shifted ? 0 : 1)
    }
}

struct SnapshotRowHighlightProbe: ViewModifier {
    let hoverID: String
    let isHighlighted: Bool
    static var highlights: [String: Bool] = [:]
    static var frames: [String: CGRect] = [:]
    static var evaluations: [String: Int] = [:]

    static func evaluated(_ hoverID: String) {
        guard Snapshot.taskExpandHover else { return }

        evaluations[hoverID, default: 0] += 1
    }

    func body(content: Content) -> some View {
        if Snapshot.taskExpandHover {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Self.frames[hoverID] = $0 }
                .onChange(of: isHighlighted, initial: true) { Self.highlights[hoverID] = isHighlighted }
                .onDisappear {
                    Self.frames[hoverID] = nil
                    Self.highlights[hoverID] = nil
                }
        } else {
            content
        }
    }
}
#endif
