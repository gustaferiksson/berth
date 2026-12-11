import BerthUI
import SwiftUI

enum ReviewScope: String, CaseIterable {
    case changes
    case pullRequests
    case commits
    case files
    case edited

    var title: String {
        switch self {
        case .changes: "Changes"
        case .pullRequests: "Pull Requests"
        case .commits: "Commits"
        case .files: "Files"
        case .edited: "Edited by Session"
        }
    }

    var symbol: String {
        switch self {
        case .changes: "plus.forwardslash.minus"
        case .pullRequests: "arrow.triangle.pull"
        case .commits: "arrow.triangle.branch"
        case .files: "folder"
        case .edited: "pencil"
        }
    }

    var shortTitle: String { self == .pullRequests ? "PRs" : self == .edited ? "Edited" : title }

    var shortcutNumber: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}

struct ReviewScopeBar: View {
    let scopes: [(scope: ReviewScope, count: Int?, isCapped: Bool)]
    let selection: ReviewScope
    let select: (ReviewScope) -> Void

    var body: some View {
        SegmentedTabs(title: "Review scope", tabs: scopes.map { item in
            SegmentedTab(value: item.scope, title: item.scope.shortTitle, symbol: item.scope.symbol, count: item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" }, help: "\(item.scope.title) (⌃\(item.scope.shortcutNumber))")
        }, selection: Binding(get: { selection }, set: { select($0) }))
            .padding(.horizontal, ReviewInset.fill)
            .padding(.vertical, 4)
            .padding(.bottom, 2)
    }
}

struct ReviewScopeEmpty: View {
    let title: String
    var detail: String?
    let symbol: String
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title2)
                .accessibilityHidden(true)
            Text(title)
                .font(.callout.weight(.medium))
            if let detail {
                Text(detail)
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(theme.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .reviewRow()
    }
}
