import BerthCore
import SwiftUI

enum FinishedMembers: String, CaseIterable {
    case show, dim, hide

    static let key = "sidebarFinishedMembers"

    var title: LocalizedStringKey {
        switch self {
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

    var topInset: Double { isFirst ? Self.gap + 2 : 0 }
    var bottomInset: Double { isLast ? Self.gap + 4 : 0 }

    var insets: EdgeInsets {
        EdgeInsets(top: topInset, leading: 8, bottom: bottomInset, trailing: 0)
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
