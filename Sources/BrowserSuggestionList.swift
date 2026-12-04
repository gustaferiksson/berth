import BerthCore
import Foundation
import SwiftUI

struct BrowserSuggestionAnchor: PreferenceKey {
    struct Presentation {
        let bounds: Anchor<CGRect>
        let list: BrowserSuggestionList
    }

    static var defaultValue: Presentation? { nil }

    static func reduce(value: inout Presentation?, nextValue: () -> Presentation?) {
        if let next = nextValue() { value = next }
    }
}

struct BrowserArrowKeys: NSViewRepresentable {
    let isActive: Bool
    let move: (Int) -> KeyPress.Result

    final class Coordinator {
        var monitor: Any?
        var move: (Int) -> KeyPress.Result = { _ in .ignored }
    }

    static func dismantleNSView(_: NSView, coordinator: Coordinator) {
        coordinator.monitor.map(NSEvent.removeMonitor)
        coordinator.monitor = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.move = move
        guard isActive else {
            coordinator.monitor.map(NSEvent.removeMonitor)
            coordinator.monitor = nil
            return
        }
        guard coordinator.monitor == nil else { return }

        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator, weak view] event in
            guard let coordinator, event.window === view?.window, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]), event.keyCode == 125 || event.keyCode == 126 else { return event }

            return coordinator.move(event.keyCode == 125 ? 1 : -1) == .handled ? nil : event
        }
    }
}

struct BrowserSuggestionList: View {
    #if DEBUG
    private(set) static var snapshotItems: [BrowserSuggestions.Item] = []
    private(set) static var snapshotHighlight: Int?
    #endif

    let items: [BrowserSuggestions.Item]
    let highlight: Int?
    let onPick: (BrowserSuggestions.Item) -> Void

    var body: some View {
        VStack(spacing: 1) {
            ForEach(items.enumerated(), id: \.element.id) { index, item in
                let switchesTab = if case .openTab = item.kind { true } else { false }
                let host = item.url.host(percentEncoded: false) ?? item.url.absoluteString
                let title = item.title.isEmpty ? host : item.title
                let detail = item.kind == .search || switchesTab ? host : item.url.absoluteString
                let symbol = if item.kind == .search {
                    "magnifyingglass"
                } else if switchesTab {
                    "square.on.square"
                } else if item.kind == .history {
                    "clock"
                } else {
                    "globe"
                }
                let isHighlighted = index == highlight
                Button { onPick(item) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol)
                            .foregroundStyle(isHighlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 13))
                                .foregroundStyle(isHighlighted ? .white : .primary)
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(isHighlighted ? .white.opacity(0.8) : .secondary)
                        }
                        Spacer(minLength: 0)
                        if switchesTab {
                            Text("Switch to Tab")
                                .font(.caption)
                                .foregroundStyle(isHighlighted ? .white.opacity(0.8) : .secondary)
                                .fixedSize()
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(isHighlighted ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(detail)
                .accessibilityHint(switchesTab ? "Switch to Tab" : "")
                .accessibilityAddTraits(isHighlighted ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 10))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        #if DEBUG
        .onChange(of: items, initial: true) {
            if Snapshot.browserSuggestionQuery != nil { Self.snapshotItems = items }
        }
        .onChange(of: highlight, initial: true) {
            if Snapshot.browserSuggestionQuery != nil { Self.snapshotHighlight = highlight }
        }
        .onDisappear {
            if Snapshot.browserSuggestionQuery != nil {
                Self.snapshotItems = []
                Self.snapshotHighlight = nil
            }
        }
        #endif
    }
}
