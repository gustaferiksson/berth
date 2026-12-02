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

struct TaskFinishedRow: View {
    let count: Int
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Text(isExpanded ? "Hide finished or idle" : "+\(count) finished or idle")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: SidebarRowLayout.titleLineHeight + SidebarRowLayout.verticalPadding)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, SidebarRowLayout.horizontalInset + StatusSlot.width + 6)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .listRowSeparator(.hidden)
    }
}
