#if DEBUG
import AppKit
import BerthCore
import BerthUI
import SwiftUI

extension Snapshot {
    struct RowHoverSample {
        let time: ContinuousClock.Instant
        let isHighlighted: Bool
        let showsClose: Bool
    }

    static var rowHoverSamples: [RowHoverSample] = []
    static var hoverRowFrame: CGRect?

    static func captureHoverProbes(store: Store, window: NSWindow) async {
        if let target = sidebarHoverTarget { await captureSidebarHover(target: target, store: store, window: window) }
        if taskExpandHover { await captureTaskExpandHover(store: store, window: window) }
        if taskSelection { await captureTaskSelection(store: store, window: window) }
    }

    static func captureSidebarHover(target: Tab.ID, store: Store, window: NSWindow) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
            print("hover: FAIL timed out")
            exit(1)
        }
        guard let view = window.contentView, store.terminals.count == 2, store.terminals.last?.id == target
        else { fail("expected two fixture terminals") }

        try? await Task.sleep(for: .seconds(2))
        store.activate(store.terminals.first.map { .tab($0.id) })
        try? await Task.sleep(for: .milliseconds(300))
        guard let row = hoverRowFrame, !row.isEmpty else { print("hover: FAIL no row geometry"); exit(1) }

        let pointer = SyntheticPointer(window: window, view: view)

        pointer.move(pointer.windowPoint(row.minX - 30, row.midY))
        try? await Task.sleep(for: .milliseconds(200))
        rowHoverSamples = []
        let start = pointer.windowPoint(row.minX + 40, row.midY)
        let rowEnd = pointer.windowPoint(row.maxX - 30, row.midY)
        for step in 0...20 {
            pointer.move(NSPoint(x: start.x + (rowEnd.x - start.x) * CGFloat(step) / 20, y: start.y))
            try? await Task.sleep(for: .milliseconds(16))
        }
        guard rowHoverSamples.last?.isHighlighted == true else { print("hover: not delivered, the synthetic pointer never highlighted the row"); exit(2) }
        guard let close = terminalCloseFrame, !close.isEmpty else { print("hover: FAIL no close button geometry"); exit(1) }

        let centre = pointer.windowPoint(close.midX, close.midY)
        for step in 1...10 {
            pointer.move(NSPoint(x: rowEnd.x + (centre.x - rowEnd.x) * CGFloat(step) / 10, y: centre.y))
            try? await Task.sleep(for: .milliseconds(16))
        }
        let holdStart = ContinuousClock.now
        for frame in 0..<60 {
            store.tabs.replaceAll(store.tabs)
            pointer.move(NSPoint(x: centre.x + CGFloat(frame % 3) - 1, y: centre.y + CGFloat(frame % 2) - 0.5))
            try? await Task.sleep(for: .milliseconds(16))
        }

        let changesDuringHold = rowHoverSamples.count(where: { $0.time >= holdStart })
        let steady = rowHoverSamples.last.map { $0.isHighlighted && $0.showsClose } ?? false
        print("hover: row \(row), close \(close), \(rowHoverSamples.count) state changes, \(changesDuringHold) during the 1 s hold")
        for sample in rowHoverSamples { print("  +\((sample.time - holdStart).formatted()) highlighted \(sample.isHighlighted) close shown \(sample.showsClose)") }
        print("hover: steady while the pointer rests on the close button \(changesDuringHold == 0 && steady ? "PASS" : "FAIL")")

        pointer.click(at: centre)
        try? await Task.sleep(for: .milliseconds(300))
        let closed = !store.tabs.contains { $0.id == target }
        print("hover: click on the close button closes the terminal \(closed ? "PASS" : "FAIL")")
        ProcessAncestry.hangUpDescendants()
        exit(changesDuringHold == 0 && steady && closed ? 0 : 1)
    }
}

@MainActor
final class SyntheticPointer {
    private let window: NSWindow
    private let view: NSView
    private(set) var cell: NSView?

    init(window: NSWindow, view: NSView) {
        self.window = window
        self.view = view
    }

    func windowPoint(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.maxY - y), to: nil)
    }

    func move(_ point: NSPoint) {
        let next = cells(under: point).first
        if next !== cell {
            send(.mouseExited, at: point, to: cell)
            send(.mouseEntered, at: point, to: next)
            cell = next
        }
        send(.mouseMoved, at: point, to: next)
    }

    func send(_ type: NSEvent.EventType, at point: NSPoint, to cell: NSView?) {
        let area = cell?.trackingAreas.first { $0.options.isSuperset(of: [.mouseEnteredAndExited, .mouseMoved]) }
        let trackingNumber = area.map { Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        let event = type == .mouseMoved
            ? NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
            : NSEvent.enterExitEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: trackingNumber, userData: nil)
        guard let event else { Snapshot.fail("could not create a mouse event") }

        window.sendEvent(event)
    }

    func click(at point: NSPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
            else { Snapshot.fail("could not create a mouse event") }

            window.sendEvent(event)
        }
    }

    func cells(under point: NSPoint) -> [NSView] {
        cells(under: point, in: view)
    }

    private func cells(under point: NSPoint, in view: NSView) -> [NSView] {
        let own = String(describing: type(of: view)).hasPrefix("CellHostingView") && view.convert(view.bounds, to: nil).contains(point) ? [view] : []
        return own + view.subviews.flatMap { cells(under: point, in: $0) }
    }
}

struct SnapshotRowHeightProbe: ViewModifier {
    let item: SidebarItem
    let hoverID: String
    let expected: CGFloat
    private static let isEnabled = UserDefaults.standard.bool(forKey: "snapshotRowHeights")
    private static var heights: [SidebarItem: (height: CGFloat, expected: CGFloat)] = [:]

    func body(content: Content) -> some View {
        if Self.isEnabled {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                print("row height \(hoverID) \(height)")
                Self.heights[item] = (height, expected)
            }
        } else {
            content
        }
    }

    static func exitStatus() -> Int32 {
        guard isEnabled else { return 0 }

        let rows = heights.values.filter { [SidebarRowLayout.twoLineHeight, SidebarRowLayout.cardHeight].contains($0.expected) }
        guard !rows.isEmpty else {
            print("row heights uniform FAIL: no session rows or task headings measured")
            return 1
        }

        let wrong = heights.filter { $0.value.height != $0.value.expected }
        guard wrong.isEmpty else {
            print("row heights uniform FAIL: \(wrong.map { "\(Int($0.value.height)) pt where \(Int($0.value.expected)) pt" }.joined(separator: ", "))")
            return 1
        }

        let cards = rows.count { $0.expected == SidebarRowLayout.cardHeight }
        print("row heights uniform PASS (\(cards) cards at \(Int(SidebarRowLayout.cardHeight)) pt, \(rows.count - cards) rows at \(Int(SidebarRowLayout.twoLineHeight)) pt, \(heights.count - rows.count) one-line and child rows at \(Int(SidebarRowLayout.oneLineHeight)) pt)")
        return 0
    }
}

struct SnapshotRowHoverProbe: ViewModifier {
    let hoverID: String
    let isHighlighted: Bool
    let showsClose: Bool

    func body(content: Content) -> some View {
        if hoverID == Snapshot.sidebarHoverTarget?.uuidString {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Snapshot.hoverRowFrame = $0 }
                .onChange(of: isHighlighted, initial: true) { record() }
                .onChange(of: showsClose) { record() }
        } else {
            content
        }
    }

    private func record() {
        Snapshot.rowHoverSamples.append(Snapshot.RowHoverSample(time: .now, isHighlighted: isHighlighted, showsClose: showsClose))
    }
}
#endif
