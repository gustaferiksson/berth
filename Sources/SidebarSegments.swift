import BerthCore
import SwiftUI

struct SidebarSegmentPicker: View {
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        ViewThatFits(in: .horizontal) {
            picker { PillSegmentLabel(title: $0.title, isSelected: $1) }
            picker { PillSegmentLabel(symbol: $0.symbol, isSelected: $1) }
        }
        .frame(maxWidth: .infinity)
    }

    private func picker(_ label: @escaping (SidebarSegment, Bool) -> PillSegmentLabel) -> some View {
        PillPicker(title: "Sidebar", values: SidebarSegment.allCases, selection: Binding(get: { store.sidebarSegment }, set: { store.sidebarSegment = $0 }), pressEffect: .glassLens) { segment, isSelected in
            label(segment, isSelected)
                .overlay(alignment: .topTrailing) {
                    if segment == .sessions, store.sidebarSegment != .sessions, store.needsAttention {
                        Circle()
                            .fill(theme.needsYou)
                            .frame(width: 6, height: 6)
                            .offset(x: 7, y: -1)
                            .help("A session needs you")
                            .accessibilityLabel("A session needs you")
                    }
                }
                .help(segment.title)
                .accessibilityLabel(segment.title)
        }
    }
}

struct ItemScopeList: View, Equatable {
    let kind: ItemKind
    @Environment(Store.self) private var store

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.kind == rhs.kind }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let model = store.itemLists
        let selected = model.query.scope
        let repositories = store.knownRepositories.sorted().prefix(12).map { ItemListScope(kind: kind, filter: .repository($0)) }
        List {
            Section {
                ForEach(ItemListScope.saved(kind)) { scope in
                    ItemScopeRow(scope: scope, counts: model.counts[scope], isSelected: scope == selected) { model.show(scope) }
                }
            } header: {
                ItemScopeHeader(title: kind == .pullRequest ? "Pull Requests" : "Issues")
            }
            .listSectionSeparator(.hidden)
            if !repositories.isEmpty {
                Section {
                    ForEach(repositories) { scope in
                        ItemScopeRow(scope: scope, counts: model.counts[scope], isSelected: scope == selected) { model.show(scope) }
                    }
                } header: {
                    ItemScopeHeader(title: "Repositories")
                }
                .listSectionSeparator(.hidden)
            }
        }
        .environment(\.sidebarRowSize, .small)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

private struct ItemScopeHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(minHeight: 20)
            .listRowInsets(EdgeInsets(top: 0, leading: 8 + SidebarRowLayout.horizontalInset, bottom: 2, trailing: 0))
    }
}

private struct ItemScopeRow: View {
    let scope: ItemListScope
    let counts: ItemListCounts?
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovering = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        HStack(spacing: 8) {
            Image(systemName: scope.symbol)
                .frame(width: 16)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
                Text(scope.title)
                    .lineLimit(1)
                    .frame(height: SidebarRowLayout.titleLineHeight, alignment: .leading)
                Text(counts.map { "\($0.open) open · \($0.closed) closed" } ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(height: SidebarRowLayout.extraLineHeight, alignment: .leading)
            }
            Spacer(minLength: 4)
            if let counts {
                Text(counts.open, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, SidebarRowLayout.verticalPadding)
        .padding(.horizontal, SidebarRowLayout.horizontalInset)
        .contentShape(.rect)
        .onTapGesture(perform: select)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(RowFill(opacity: isSelected ? 0.18 : isHovering ? 0.06 : 0, color: isSelected ? .accentColor : .primary, cornerRadius: 6, verticalInset: 1))
    }
}
