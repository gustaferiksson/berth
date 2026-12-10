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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsLens = false
    @State private var lensTick = 0
    @Namespace private var lens

    var body: some View {
        ViewThatFits(in: .horizontal) {
            control(showsIcons: true)
            control(showsIcons: false)
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.vertical, 4)
        .padding(.bottom, 2)
        .task(id: lensTick) {
            guard showsLens else { return }

            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.spring(duration: 0.35, bounce: 0.25)) { showsLens = false }
        }
    }

    private func control(showsIcons: Bool) -> some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                ForEach(scopes, id: \.scope) { item in
                    segment(item, showsIcons: showsIcons)
                }
            }
            .padding(2)
            .background {
                Color.clear.glassEffect(.regular.tint(.primary.opacity(0.1)), in: .capsule)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review scope")
    }

    private func segment(_ item: (scope: ReviewScope, count: Int?, isCapped: Bool), showsIcons: Bool) -> some View {
        let isSelected = item.scope == selection
        let count = item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" }
        return Button {
            guard !reduceMotion else {
                withAnimation(.easeInOut(duration: 0.2)) { select(item.scope) }
                return
            }

            withAnimation(.spring(duration: 0.4, bounce: 0.3)) {
                showsLens = true
                select(item.scope)
            }
            lensTick += 1
        } label: {
            HStack(spacing: 4) {
                if showsIcons || count == nil {
                    Image(systemName: item.scope.symbol)
                        .accessibilityHidden(true)
                }
                if let count {
                    Text(verbatim: count)
                        .font(.caption.monospacedDigit())
                } else if !showsIcons {
                    Text(verbatim: item.scope.title)
                        .font(.caption)
                }
            }
            .lineLimit(1)
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 26)
            .contentShape(.capsule)
        }
        .buttonStyle(ScopeSegmentStyle(isSelected: isSelected, showsLens: showsLens && !reduceMotion, lens: lens))
        .help("\(item.scope.title) (⌃\(item.scope.shortcutNumber))")
        .accessibilityLabel(item.scope.title)
        .accessibilityValue(count ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Selection rests as a solid capsule; while pressed or just clicked it becomes an oversized clear glass lens.
private struct ScopeSegmentStyle: ButtonStyle {
    let isSelected: Bool
    let showsLens: Bool
    let lens: Namespace.ID
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isLens = !reduceMotion && (configuration.isPressed || (isSelected && showsLens))
        return configuration.label
            .background {
                if isLens {
                    Color.clear
                        .glassEffect(.clear.interactive(), in: .capsule)
                        .glassEffectID("lens", in: lens)
                        .scaleEffect(x: 1.1, y: 1.35)
                } else if isSelected {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.primary.opacity(0.22) : Color.white)
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        .transition(.opacity)
                }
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
