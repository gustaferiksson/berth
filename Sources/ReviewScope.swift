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

    var filterPrompt: String {
        switch self {
        case .pullRequests: "Filter pull requests"
        case .commits: "Filter commits"
        default: "Filter files"
        }
    }

    var shortcutNumber: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}

struct ReviewScopeBar: View {
    let scopes: [(scope: ReviewScope, count: Int?, isCapped: Bool)]
    let selection: ReviewScope
    let select: (ReviewScope) -> Void
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(scopes, id: \.scope) { item in
                let isSelected = item.scope == selection
                Button {
                    select(item.scope)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item.scope.symbol)
                            .accessibilityHidden(true)
                        if let count = item.count {
                            Text(verbatim: "\(count.formatted())\(item.isCapped ? "+" : "")")
                                .font(.caption.monospacedDigit())
                        }
                    }
                    .foregroundStyle(isSelected ? theme.foreground : theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .background(theme.foreground.opacity(isSelected ? 0.14 : 0), in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(item.scope.title) (⌃\(item.scope.shortcutNumber))")
                .accessibilityLabel(item.scope.title)
                .accessibilityValue(item.count.map { "\($0)\(item.isCapped ? "+" : "")" } ?? "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(theme.foreground.opacity(0.05), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.foreground.opacity(0.1)))
        .padding(.horizontal, ReviewInset.fill)
        .padding(.bottom, 6)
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
