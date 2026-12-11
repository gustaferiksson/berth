#if DEBUG
import AppKit
import BerthUI
import SwiftUI

@MainActor
extension Snapshot {
    // Drags the Review panel's inspector divider to `-snapshotPanelColumnWidth`, then prints the width the column accepts and the narrowest width its content reports.
    static func settleSidebars(window: NSWindow, store: Store) async {
        await scrollSidebarToEnd(window: window)
        try? await Task.sleep(for: .seconds(3))
        await forcePanelColumnWidth(window: window, store: store)
    }

    private static func forcePanelColumnWidth(window: NSWindow, store: Store) async {
        let requested = UserDefaults.standard.double(forKey: "snapshotPanelColumnWidth")
        guard requested > 0, let content = window.contentView else { return }

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let splits = descendants(content).compactMap { $0 as? NSSplitView }
        guard let split = splits.first(where: { ($0.delegate as? NSSplitViewController)?.splitViewItems.contains { $0.behavior == .inspector } == true }),
              let item = (split.delegate as? NSSplitViewController)?.splitViewItems.first(where: { $0.behavior == .inspector })
        else {
            print("panel column: no inspector split")
            return
        }

        // swiftlint:disable:next hosting_without_sizing_options - only asked for its size, never shown
        let panel = NSHostingController(rootView: SessionPanel().environment(store).environment(\.ghosttyTheme, store.theme))
        let narrowest = panel.sizeThatFits(in: CGSize(width: 0, height: 800)).width
        split.setPosition(split.bounds.width - requested - split.dividerThickness, ofDividerAt: split.arrangedSubviews.count - 2)
        try? await Task.sleep(for: .seconds(1.5))
        print("panel column requested \(requested), got \(item.viewController.view.frame.width), declared minimum \(item.minimumThickness), content minimum \(narrowest)")
    }
}
#endif
