import BerthCore
import SwiftUI

enum FinishedMembers: String, CaseIterable {
    case count, show, dim, hide

    static let key = "sidebarFinishedMembers"

    var title: LocalizedStringKey {
        switch self {
        case .count: "Collapse into a count"
        case .show: "Show"
        case .dim: "Show dimmed"
        case .hide: "Hide"
        }
    }
}

struct TaskCardPosition: Equatable {
    static let gap = 6.0

    let isFirst: Bool
    let isLast: Bool

    var insets: EdgeInsets {
        EdgeInsets(top: isFirst ? Self.gap : 0, leading: 8, bottom: isLast ? Self.gap : 0, trailing: 0)
    }
}

struct TaskCardBackground: View {
    let position: TaskCardPosition

    var body: some View {
        let radius = 10.0
        UnevenRoundedRectangle(
            topLeadingRadius: position.isFirst ? radius : 0,
            bottomLeadingRadius: position.isLast ? radius : 0,
            bottomTrailingRadius: position.isLast ? radius : 0,
            topTrailingRadius: position.isFirst ? radius : 0,
            style: .continuous
        )
        .fill(Color.primary.opacity(0.05))
        .padding(.horizontal, 8)
        .padding(.top, position.isFirst ? TaskCardPosition.gap : 0)
        .padding(.bottom, position.isLast ? TaskCardPosition.gap : 0)
    }
}

struct TaskFinishedRow: View {
    let count: Int
    let isExpanded: Bool
    let toggle: () -> Void

    private let card = TaskCardPosition(isFirst: false, isLast: true)

    var body: some View {
        Button(action: toggle) {
            Text(isExpanded ? "Hide finished or idle" : "+\(count) finished or idle")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: SidebarRowLayout.titleLineHeight + SidebarRowLayout.verticalPadding + 6, alignment: .top)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, SidebarRowLayout.horizontalInset + StatusSlot.width + 6)
        .listRowInsets(card.insets)
        .listRowBackground(TaskCardBackground(position: card))
        .listRowSeparator(.hidden)
    }
}
