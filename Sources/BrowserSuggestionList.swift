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

struct BrowserSuggestionList: View {
    #if DEBUG
    private(set) static var snapshotItems: [BrowserSuggestions.Item] = []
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
                Button { onPick(item) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 13, weight: .medium))
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if switchesTab {
                            Text("Switch to Tab")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(index == highlight ? 0.18 : 0), in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(detail)
                .accessibilityHint(switchesTab ? "Switch to Tab" : "")
                .accessibilityAddTraits(index == highlight ? .isSelected : [])
            }
        }
        .padding(4)
        .background { RoundedRectangle(cornerRadius: 10).fill(.regularMaterial) }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        #if DEBUG
        .onChange(of: items, initial: true) {
            if Snapshot.browserSuggestionQuery != nil { Self.snapshotItems = items }
        }
        .onDisappear {
            if Snapshot.browserSuggestionQuery != nil { Self.snapshotItems = [] }
        }
        #endif
    }
}
