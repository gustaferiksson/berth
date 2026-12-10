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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pressed: ReviewScope?
    @State private var frames: [ReviewScope: CGRect] = [:]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(.iconTitleCount)
            bar(.titles)
            bar(.iconCount)
            bar(.icons)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review scope")
        .padding(.horizontal, ReviewInset.fill)
        .padding(.vertical, 4)
        .padding(.bottom, 2)
    }

    private var spring: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.22)
    }

    private func bar(_ layout: ReviewScopeLayout) -> some View {
        HStack(spacing: 0) {
            ForEach(scopes, id: \.scope) { segment($0, layout: layout) }
        }
        .padding(3)
        .coordinateSpace(.named("scopeBar"))
        .background { thumb }
        .background {
            Color.clear.glassEffect(.regular.tint(Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07)), in: .capsule)
        }
    }

    @ViewBuilder private var thumb: some View {
        let target = pressed ?? selection
        let isLens = pressed != nil
        if let rect = frames[target] {
            ZStack {
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.3) : Color.white)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 2, y: 1)
                    .opacity(isLens ? 0 : 1)
                if isLens {
                    Color.clear
                        .glassEffect(.clear, in: .capsule)
                        .transition(.opacity)
                }
            }
            .scaleEffect(x: isLens ? 1.1 : 1, y: isLens ? 1.22 : 1)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .animation(spring, value: target)
            .animation(spring, value: isLens)
            .allowsHitTesting(false)
        }
    }

    private func segment(_ item: (scope: ReviewScope, count: Int?, isCapped: Bool), layout: ReviewScopeLayout) -> some View {
        let isSelected = item.scope == selection
        let count = item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" }
        return Button {
            select(item.scope)
        } label: {
            HStack(spacing: 5) {
                if layout.showsIcon {
                    Image(systemName: item.scope.symbol)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .accessibilityHidden(true)
                }
                if layout.showsTitle {
                    ZStack {
                        Text(item.scope.shortTitle).fontWeight(.semibold).hidden()
                        Text(item.scope.shortTitle).fontWeight(isSelected ? .semibold : .regular)
                    }
                }
                if layout.showsCount, let count {
                    Text(verbatim: count)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 29)
            .contentShape(.capsule)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("scopeBar")) } action: { frames[item.scope] = $0 }
        }
        .buttonStyle(ScopePressStyle { isPressed in
            if isPressed {
                pressed = item.scope
            } else if pressed == item.scope {
                pressed = nil
            }
        })
        .help("\(item.scope.title) (⌃\(item.scope.shortcutNumber))")
        .accessibilityLabel(item.scope.title)
        .accessibilityValue(count ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ScopePressStyle: ButtonStyle {
    let onPressChange: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in onPressChange(isPressed) }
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
