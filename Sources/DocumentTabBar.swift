import SwiftUI

struct DocumentTabItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    var help: String
    var dot: Color?
    var isPreview = false
}

struct DocumentTabAction {
    let title: String
    var isEnabled = true
    var startsSection = false
    let perform: () -> Void
}

struct DocumentTabBar: View {
    static let height = 28.0

    let items: [DocumentTabItem]
    let selection: UUID?
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let move: (UUID, Int) -> Void
    let actions: (UUID) -> [DocumentTabAction]
    @State private var nativeFailed = false

    var body: some View {
        Group {
            if NativeTabBar.isSupported, !nativeFailed {
                NativeTabBar(items: items, selection: selection, select: select, close: close, move: move, actions: actions) { nativeFailed = true }
            } else {
                FallbackTabStrip(items: items, selection: selection, select: select, close: close, move: move, actions: actions)
            }
        }
        .frame(height: Self.height)
    }
}

private struct FallbackTabStrip: View {
    let items: [DocumentTabItem]
    let selection: UUID?
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let move: (UUID, Int) -> Void
    let actions: (UUID) -> [DocumentTabAction]
    @State private var hovered: UUID?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                tab(item, at: index)
                if index < items.count - 1 {
                    Rectangle()
                        .fill(.separator)
                        .frame(width: 1, height: 16)
                        .opacity(showsSeparator(after: index) ? 1 : 0)
                }
            }
        }
        .padding(2)
        .frame(height: DocumentTabBar.height)
        .background(.fill.tertiary, in: .capsule)
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .padding(.horizontal, 8)
    }

    private func showsSeparator(after index: Int) -> Bool {
        let neighbours = [items[index].id, items[index + 1].id]
        return !neighbours.contains { $0 == selection || $0 == hovered }
    }

    private func tab(_ item: DocumentTabItem, at index: Int) -> some View {
        let isSelected = item.id == selection
        return ZStack {
            Text(item.title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .italic(item.isPreview)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .padding(.horizontal, 24)
            HStack {
                Button("Close Tab", systemImage: "xmark") { close(item.id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .opacity(hovered == item.id ? 1 : 0)
                    .allowsHitTesting(hovered == item.id)
                Spacer()
                if let dot = item.dot {
                    Circle().fill(dot).frame(width: 7, height: 7).frame(width: 16, height: 16)
                }
            }
            .padding(.horizontal, 5)
        }
        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
        .background {
            if isSelected {
                Capsule()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
            } else if hovered == item.id {
                Capsule().fill(.fill.tertiary)
            }
        }
        .contentShape(.capsule)
        .onTapGesture { select(item.id) }
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .draggable(item.id.uuidString)
        .dropDestination(for: String.self) { dropped, _ in
            guard let id = dropped.first.flatMap(UUID.init(uuidString:)) else { return false }

            move(id, index)
            return true
        }
        .help(item.help)
        .contextMenu {
            ForEach(Array(actions(item.id).enumerated()), id: \.offset) { _, action in
                if action.startsSection { Divider() }
                Button(action.title, action: action.perform)
                    .disabled(!action.isEnabled)
            }
        }
    }
}
