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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ReviewScopeControl(scopes: scopes, selection: selection, layout: .iconsAndCounts, select: select)
            ReviewScopeControl(scopes: scopes, selection: selection, layout: .iconsOnly, select: select)
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.vertical, 4)
        .padding(.bottom, 2)
    }
}

private enum ReviewScopeLayout {
    case iconsAndCounts
    case iconsOnly
}

private struct ReviewScopeControl: NSViewRepresentable {
    let scopes: [(scope: ReviewScope, count: Int?, isCapped: Bool)]
    let selection: ReviewScope
    let layout: ReviewScopeLayout
    let select: (ReviewScope) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSGlassEffectView {
        let control = NSSegmentedControl()
        control.segmentStyle = .automatic
        control.trackingMode = .selectOne
        control.segmentDistribution = .fillEqually
        control.controlSize = .large
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        control.setAccessibilityLabel("Review scope")

        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.3)
        glass.cornerRadius = 100
        glass.contentView = control
        return glass
    }

    func updateNSView(_ glass: NSGlassEffectView, context: Context) {
        guard let control = glass.contentView as? NSSegmentedControl else { return }

        context.coordinator.scopes = scopes.map(\.scope)
        context.coordinator.select = select
        control.segmentCount = scopes.count
        for (index, item) in scopes.enumerated() {
            let count = layout == .iconsAndCounts ? item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" } : nil
            control.setLabel(count ?? "", forSegment: index)
            control.setImage(NSImage(systemSymbolName: item.scope.symbol, accessibilityDescription: nil), forSegment: index)
            control.setToolTip("\(item.scope.title) (⌃\(item.scope.shortcutNumber))", forSegment: index)
            control.setWidth(0, forSegment: index)
        }
        control.selectedSegment = scopes.firstIndex { $0.scope == selection } ?? -1
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView glass: NSGlassEffectView, context _: Context) -> CGSize? {
        guard let control = glass.contentView else { return nil }

        let ideal = control.fittingSize
        let width = layout == .iconsOnly ? proposal.width ?? ideal.width : max(ideal.width, proposal.width ?? ideal.width)
        return CGSize(width: width, height: ideal.height)
    }

    final class Coordinator: NSObject {
        var scopes: [ReviewScope] = []
        var select: (ReviewScope) -> Void = { _ in }

        @objc func changed(_ control: NSSegmentedControl) {
            guard scopes.indices.contains(control.selectedSegment) else { return }

            select(scopes[control.selectedSegment])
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
