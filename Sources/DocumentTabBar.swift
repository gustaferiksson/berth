import AppKit
import BerthUI
import SwiftUI

struct DocumentTabItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    var detail: String?
    var help: String
    var symbol: String
    var dot: Color?
    var isPreview = false
    var isMovable = true
}

struct DocumentTabAction {
    let title: String
    var isEnabled = true
    var startsSection = false
    let perform: () -> Void
}

private struct TabDrag: Equatable {
    let id: UUID
    var target: Int
}

private struct SelectionSlot: Equatable {
    let id: UUID?
    let index: Int?
}

struct DocumentTabBar: View {
    static let height = PillStyle.compactHeight + 2 * PillStyle.compactInset

    let items: [DocumentTabItem]
    let selection: UUID?
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let keep: (UUID) -> Void
    let move: (UUID, Int) -> Void
    let actions: (UUID) -> [DocumentTabAction]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionSpace
    @State private var widths: [UUID: CGFloat] = [:]
    @State private var drag: TabDrag?
    @State private var pendingOrder: [UUID]?
    @State private var available = 0.0
    @State private var fadesLeading = false
    @State private var fadesTrailing = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let spring = reduceMotion ? PillStyle.reducedMotion : PillStyle.spring
        let shown = shownItems
        ScrollViewReader { proxy in
            HuggingScroll {
                ScrollView(.horizontal) {
                    FittingTabs(width: available - 2 * PillStyle.compactInset) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            DocumentTab(
                                item: item,
                                isSelected: item.id == selection,
                                selectionSpace: selectionSpace,
                                spring: spring,
                                select: { select(item.id) },
                                close: { close(item.id) },
                                keep: { keep(item.id) },
                                drag: { dragged(item.id, by: $0, spring: spring) },
                                land: { landing(item.id, at: $0) },
                                drop: { dropped(item.id, at: $0) },
                                actions: { actions(item.id) }
                            )
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[item.id] = $0 }
                            .offset(x: shift(at: index))
                            .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
                        }
                    }
                    .padding(PillStyle.compactInset)
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.x > PillStyle.compactInset + 1 } action: { _, fades in fadesLeading = fades }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.x + $0.containerSize.width < $0.contentSize.width - PillStyle.compactInset - 1 } action: { _, fades in fadesTrailing = fades }
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: fadesLeading ? 16 : 0)
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: fadesTrailing ? 16 : 0)
                    }
                    .animation(spring, value: [fadesLeading, fadesTrailing])
                }
            }
            #if DEBUG
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Snapshot.recordTabFrame($0, for: "document tab strip") }
            #endif
            .background { PillTrack().opacity(items.isEmpty ? 0 : 1) }
            .clipShape(.capsule)
            .animation(spring, value: items)
            .animation(spring, value: selection)
            .onChange(of: items.map(\.id)) { pendingOrder = nil }
            .task(id: SelectionSlot(id: selection, index: shown.firstIndex { $0.id == selection })) {
                guard let selection else { return }

                await Task.yield()
                guard drag == nil else { return }

                withAnimation(spring) { proxy.scrollTo(selection) }
                // scrollTo is ignored while the hugging frame is still springing open after a batch of tabs.
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, drag == nil else { return }

                withAnimation(spring) { proxy.scrollTo(selection) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
        .frame(height: Self.height)
    }

    private var shownItems: [DocumentTabItem] {
        guard let pendingOrder, pendingOrder.count == items.count else { return items }

        return pendingOrder.compactMap { id in items.first { $0.id == id } }
    }

    private func clamped(_ offset: CGFloat, for id: UUID) -> CGFloat {
        let ids = shownItems.filter(\.isMovable).map(\.id)
        guard let from = ids.firstIndex(of: id) else { return 0 }

        let before = ids[..<from].reduce(0) { $0 + (widths[$1] ?? 0) }
        let after = ids[(from + 1)...].reduce(0) { $0 + (widths[$1] ?? 0) }
        return min(max(offset, -before), after)
    }

    private func target(of id: UUID, offset: CGFloat) -> Int? {
        let ids = shownItems.filter(\.isMovable).map(\.id)
        guard let from = ids.firstIndex(of: id) else { return nil }

        let neighbours = offset > 0 ? Array(ids[(from + 1)...]) : Array(ids[..<from].reversed())
        var travelled = 0.0
        var steps = 0
        for neighbour in neighbours {
            let width = widths[neighbour] ?? 0
            guard abs(offset) > travelled + width / 2 else { break }

            travelled += width
            steps += 1
        }
        return offset > 0 ? from + steps : from - steps
    }

    private func dragged(_ id: UUID, by offset: CGFloat, spring: Animation) -> CGFloat {
        let offset = clamped(offset, for: id)
        guard let target = target(of: id, offset: offset) else { return offset }

        let next = TabDrag(id: id, target: target)
        if drag != next { withAnimation(spring) { drag = next } }
        return offset
    }

    private func landing(_ id: UUID, at offset: CGFloat) -> CGFloat {
        let ids = shownItems.filter(\.isMovable).map(\.id)
        guard let from = ids.firstIndex(of: id), let target = target(of: id, offset: clamped(offset, for: id)) else { return 0 }

        let passed = target > from ? ids[(from + 1)...target] : ids[target..<from]
        let width = passed.reduce(0) { $0 + (widths[$1] ?? 0) }
        return target > from ? width : -width
    }

    private func dropped(_ id: UUID, at offset: CGFloat) {
        let target = target(of: id, offset: clamped(offset, for: id))
        let ids = shownItems.map(\.id)
        drag = nil
        guard let target, let from = ids.firstIndex(of: id), target != from else { return }

        var landed = ids
        landed.insert(landed.remove(at: from), at: target)
        pendingOrder = landed
        move(id, target)
    }

    private func shift(at index: Int) -> CGFloat {
        guard let drag, let from = shownItems.firstIndex(where: { $0.id == drag.id }) else { return 0 }

        let width = widths[drag.id] ?? 0
        if from < index, index <= drag.target { return -width }
        if drag.target <= index, index < from { return width }
        return 0
    }
}

private struct DocumentTab: View {
    let item: DocumentTabItem
    let isSelected: Bool
    let selectionSpace: Namespace.ID
    let spring: Animation
    let select: () -> Void
    let close: () -> Void
    let keep: () -> Void
    let drag: (CGFloat) -> CGFloat
    let land: (CGFloat) -> CGFloat
    let drop: (CGFloat) -> Void
    let actions: () -> [DocumentTabAction]
    @State private var isHovering = false
    @State private var isDragging = false
    @State private var dragOffset = 0.0
    @State private var middleClick: Any?

    private func label(weight: Font.Weight) -> Text {
        // italic after fontWeight is dropped on macOS 26 and later.
        let title = Text(item.title).italic(item.isPreview).fontWeight(weight)
        guard let detail = item.detail else { return title }

        return Text("\(title) \(Text(detail).foregroundStyle(.secondary))")
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let isHovered = isHovering || Snapshot.forcedHover.contains(item.title)
        let showsClose = isHovered || isSelected
        HStack(spacing: 4) {
            ZStack {
                Image(systemName: item.symbol)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                    .opacity(showsClose ? 0 : 1)
                Button("Close Tab", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(PillButtonStyle(width: 16, height: 16))
                    .font(.system(size: 8, weight: .bold))
                    .opacity(showsClose ? 1 : 0)
                    .allowsHitTesting(showsClose)
            }
            .frame(width: 16, height: 16)
            ZStack(alignment: .leading) {
                label(weight: .semibold).hidden()
                label(weight: isSelected ? .semibold : .regular)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 180, alignment: .leading)
            if let dot = item.dot {
                Circle()
                    .fill(dot)
                    .frame(width: 6, height: 6)
                    .padding(.leading, 1)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .foregroundStyle(isSelected ? .primary : .secondary)
        .padding(.leading, 3)
        .padding(.trailing, 10)
        .frame(height: PillStyle.compactHeight)
        .background {
            if isSelected {
                PillThumb().matchedGeometryEffect(id: "selection", in: selectionSpace)
            } else {
                Capsule().fill(Color.primary.opacity(0.07)).opacity(isHovered ? 1 : 0)
            }
        }
        .contentShape(.capsule)
        .animation(.spring(duration: 0.2), value: isHovered)
        .offset(x: dragOffset)
        .zIndex(isDragging ? 1 : 0)
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded { keep() })
        .highPriorityGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        select()
                    }
                    dragOffset = drag(value.translation.width)
                }
                .onEnded { value in
                    withAnimation(spring, completionCriteria: .removed) {
                        dragOffset = land(value.translation.width)
                    } completion: {
                        var settled = Transaction()
                        settled.disablesAnimations = true
                        withTransaction(settled) {
                            isDragging = false
                            dragOffset = 0
                            drop(value.translation.width)
                        }
                    }
                },
            including: item.isMovable ? .all : .none
        )
        .onHover { isHovering = $0 }
        #if DEBUG
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Snapshot.recordTabFrame($0, for: item.title) }
        #endif
        .onChange(of: isHovered, initial: true) { _, hovering in
            if let middleClick { NSEvent.removeMonitor(middleClick) }
            middleClick = hovering ? NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [close] event in
                guard event.buttonNumber == 2 else { return event }

                close()
                return nil
            } : nil
        }
        .onDisappear {
            if let middleClick { NSEvent.removeMonitor(middleClick) }
        }
        .help(item.help)
        .contextMenu {
            ForEach(Array(actions().enumerated()), id: \.offset) { _, action in
                if action.startsSection { Divider() }
                Button(action.title, action: action.perform)
                    .disabled(!action.isEnabled)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, item.detail].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) { select() }
        .accessibilityAction(named: "Close Tab") { close() }
    }
}

private struct FittingTabs: Layout {
    static let minimumWidth = 80.0

    let width: CGFloat

    func sizeThatFits(proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let sizes = fitted(subviews)
        return CGSize(width: sizes.reduce(0) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var x = bounds.minX
        for (subview, size) in zip(subviews, fitted(subviews)) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width
        }
    }

    private func fitted(_ subviews: Subviews) -> [CGSize] {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        var remaining = width
        var count = CGFloat(ideals.count)
        var cap = CGFloat.infinity
        for ideal in ideals.map(\.width).sorted() where width > 0 {
            guard ideal * count > remaining else {
                remaining -= ideal
                count -= 1
                continue
            }

            let share = remaining / count
            cap = share >= Self.minimumWidth ? share : .infinity
            break
        }
        return ideals.map { CGSize(width: min($0.width, cap), height: $0.height) }
    }
}

private struct HuggingScroll: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: min(proposal.width ?? ideal.width, ideal.width), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
