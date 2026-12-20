import BerthUI
import SwiftUI

private struct PanelContent: View {
    let store: Store

    var body: some View {
        SessionPanel()
            .hotReloadable()
            .scrollContentBackground(.hidden)
            .environment(store)
            .environment(\.openURL, store.linkOpeningAction)
            .environment(\.ghosttyTheme, store.theme)
    }
}

@MainActor
final class PanelHost {
    private var host: NSHostingView<PanelContent>?

    func layout(in slot: PanelSlot.Slot, store: Store) {
        guard slot.bounds.width >= 220, slot.bounds.height > 0 else { return }

        if slot.placement == .hidden, let current = host?.superview as? PanelSlot.Slot, current.placement == .column { return }

        if host == nil {
            let view = NSHostingView(rootView: PanelContent(store: store))
            view.sizingOptions = []
            view.safeAreaRegions = []
            view.wantsLayer = true
            host = view
        }
        guard let host else { return }

        if host.superview !== slot {
            host.layer?.opacity = slot.placement == .hidden ? 0 : 1
            slot.addSubview(host)
        }
        if host.frame != slot.bounds { host.frame = slot.bounds }
    }
}

struct PanelSlot: NSViewRepresentable {
    enum Placement { case hidden, column }

    final class Slot: NSView {
        let placement: Placement
        let panel: PanelHost
        let store: Store

        init(_ slot: PanelSlot) {
            placement = slot.placement
            panel = slot.panel
            store = slot.store
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is unavailable")
        }

        override func layout() {
            super.layout()
            panel.layout(in: self, store: store)
        }
    }

    let panel: PanelHost
    let store: Store
    let placement: Placement

    func makeNSView(context _: Context) -> Slot { Slot(self) }

    func updateNSView(_: Slot, context _: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: Slot, context _: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
