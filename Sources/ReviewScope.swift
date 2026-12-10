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
    @Environment(\.colorScheme) private var colorScheme
    @State private var pressed: ReviewScope?
    @Namespace private var lens
    @Namespace private var pill

    var body: some View {
        Group {
            if #available(macOS 27, *) {
                ViewThatFits(in: .horizontal) {
                    ReviewScopeControl(scopes: scopes, selection: selection, showsIcons: true, select: select)
                    ReviewScopeControl(scopes: scopes, selection: selection, showsIcons: false, select: select)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    control(showsIcons: true)
                    control(showsIcons: false)
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.2), value: selection)
                .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.3), value: pressed)
            }
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.vertical, 4)
        .padding(.bottom, 2)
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
            select(item.scope)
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
            .background {
                if isSelected {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.primary.opacity(0.22) : Color.white)
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        .matchedGeometryEffect(id: "selection", in: pill)
                }
            }
            .background {
                if pressed == item.scope {
                    Color.clear
                        .glassEffect(.clear.interactive(), in: .capsule)
                        .glassEffectID("lens", in: lens)
                        .scaleEffect(x: 1.1, y: 1.35)
                }
            }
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

@available(macOS 27, *)
private struct ReviewScopeControl: NSViewRepresentable {
    let scopes: [(scope: ReviewScope, count: Int?, isCapped: Bool)]
    let selection: ReviewScope
    let showsIcons: Bool
    let select: (ReviewScope) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.role = .tabs
        control.trackingMode = .selectOne
        control.segmentDistribution = .fillEqually
        control.controlSize = .large
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        control.setAccessibilityLabel("Review scope")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.scopes = scopes.map(\.scope)
        context.coordinator.select = select
        control.segmentCount = scopes.count
        for (index, item) in scopes.enumerated() {
            let count = item.count.map { "\($0.formatted())\(item.isCapped ? "+" : "")" }
            control.setLabel(count ?? (showsIcons ? "" : item.scope.title), forSegment: index)
            control.setImage(
                showsIcons || count == nil ? NSImage(systemSymbolName: item.scope.symbol, accessibilityDescription: nil) : nil,
                forSegment: index
            )
            control.setToolTip("\(item.scope.title) (⌃\(item.scope.shortcutNumber))", forSegment: index)
            control.setWidth(0, forSegment: index)
        }
        control.selectedSegment = scopes.firstIndex { $0.scope == selection } ?? -1
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context _: Context) -> CGSize? {
        let ideal = control.fittingSize
        return CGSize(width: max(ideal.width, proposal.width ?? ideal.width), height: ideal.height)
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
