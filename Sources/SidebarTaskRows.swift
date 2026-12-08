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

    static let inner = 4.0

    var topInset: Double { isFirst ? Self.gap + Self.inner : 0 }
    var bottomInset: Double { isLast ? Self.gap + Self.inner : 0 }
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
        .fill(.ultraThinMaterial)
        .opacity(0.35)
        .padding(.horizontal, 8)
        .padding(.top, position.isFirst ? TaskCardPosition.gap : 0)
        .padding(.bottom, position.isLast ? TaskCardPosition.gap : 0)
    }
}

@MainActor
extension SessionTask {
    func sharedSidebarPullRequest(in store: Store) -> PullRequest? {
        guard let first = sessions.first.flatMap({ store.pullRequests(of: $0).first }), sessions.dropFirst().allSatisfy({ session in
            guard let candidate = store.pullRequests(of: session).first else { return false }

            return candidate.number == first.number && candidate.repository.lowercased() == first.repository.lowercased()
        }) else { return nil }

        return first.pullRequest
    }
}
