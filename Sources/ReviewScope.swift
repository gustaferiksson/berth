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

private enum ReviewScopeLayout {
    case iconsAndCounts
    case countsAndTitles
    case iconsOnly
}

struct ReviewScopeBar: View {
    let scopes: [(scope: ReviewScope, count: Int?, isCapped: Bool)]
    let selection: ReviewScope
    let select: (ReviewScope) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pressed: ReviewScope?
    @State private var lensAt: ReviewScope?
    @State private var releaseTick = 0
    @Namespace private var lens
    @Namespace private var pill

    var body: some View {
        ViewThatFits(in: .horizontal) {
            control(.iconsAndCounts)
            control(.countsAndTitles)
            control(.iconsOnly)
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.vertical, 4)
        .padding(.bottom, 2)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.2), value: selection)
        .task(id: pressed) {
            guard let pressed else { return }

            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }

            withAnimation(.spring(duration: 0.4, bounce: 0.3)) { lensAt = pressed }
        }
        .task(id: releaseTick) {
            guard releaseTick > 0 else { return }

            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }

            withAnimation(.spring(duration: 0.4, bounce: 0.3)) { lensAt = selection }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }

            withAnimation(.spring(duration: 0.35, bounce: 0.25)) { lensAt = nil }
        }
    }

    private func control(_ layout: ReviewScopeLayout) -> some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                ForEach(scopes, id: \.scope) { item in
                    segment(item, layout: layout)
                }
            }
            .padding(2)
            .background {
                Capsule().fill(Color.primary.opacity(0.1))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review scope")
    }

    private func segment(_ item: (scope: ReviewScope, count: Int?, isCapped: Bool), layout: ReviewScopeLayout) -> some View {
        let isSelected = item.scope == selection
        let count = layout == .iconsOnly ? nil : item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" }
        return Button {
            select(item.scope)
        } label: {
            HStack(spacing: 4) {
                if layout != .countsAndTitles || count == nil {
                    Image(systemName: item.scope.symbol)
                        .accessibilityHidden(true)
                }
                if let count {
                    Text(verbatim: count)
                        .font(.caption.monospacedDigit())
                } else if layout == .countsAndTitles {
                    Text(verbatim: item.scope.title)
                        .font(.caption)
                }
            }
            .lineLimit(1)
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 26)
            .contentShape(.capsule)
            .background {
                if lensAt == item.scope {
                    Color.clear
                        .glassEffect(.clear.interactive(), in: .capsule)
                        .glassEffectID("lens", in: lens)
                        .scaleEffect(x: 1.1, y: 1.35)
                } else if isSelected, lensAt == nil {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.primary.opacity(0.22) : Color.white)
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        .matchedGeometryEffect(id: "selection", in: pill)
                }
            }
        }
        .buttonStyle(ScopePressStyle { isPressed in
            guard !reduceMotion else { return }

            pressed = isPressed ? item.scope : nil
            if isPressed {
                withAnimation(.spring(duration: 0.4, bounce: 0.3)) { lensAt = selection }
            } else {
                releaseTick += 1
            }
        })
        .help("\(item.scope.title) (⌃\(item.scope.shortcutNumber))")
        .accessibilityLabel(item.scope.title)
        .accessibilityValue(item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" } ?? "")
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
