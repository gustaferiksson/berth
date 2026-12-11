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

    var filterPrompt: String {
        switch self {
        case .pullRequests: "Filter pull requests"
        case .commits: "Filter commits"
        default: "Filter files"
        }
    }

    var shortcutNumber: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}

private enum ReviewScopeLayout {
    case iconTitleCount
    case titles
    case iconCount
    case icons

    var showsIcon: Bool { self != .titles }
    var showsTitle: Bool { self == .iconTitleCount || self == .titles }
    var showsCount: Bool { self == .iconTitleCount || self == .iconCount }
}

struct ReviewScopeBar: View {
    let scopes: [(scope: ReviewScope, count: Int?, isCapped: Bool)]
    let selection: ReviewScope
    let select: (ReviewScope) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(.iconTitleCount)
            bar(.titles)
            bar(.iconCount)
            bar(.icons)
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.vertical, 4)
        .padding(.bottom, 2)
    }

    private func bar(_ layout: ReviewScopeLayout) -> some View {
        PillPicker(title: "Review scope", values: scopes.map(\.scope), selection: Binding(get: { selection }, set: { select($0) }), pressEffect: .glassLens) { scope, isSelected in
            let item = scopes.first { $0.scope == scope }
            let count = item?.count.map { "\($0.formatted())\(item?.isCapped == true ? "+" : "")" }
            PillSegmentLabel(symbol: layout.showsIcon ? scope.symbol : nil, title: layout.showsTitle ? scope.shortTitle : nil, count: layout.showsCount ? count : nil, isSelected: isSelected)
                .help("\(scope.title) (⌃\(scope.shortcutNumber))")
                .accessibilityLabel(scope.title)
                .accessibilityValue(count ?? "")
        }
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
