import BerthCore
import SwiftUI
import UniformTypeIdentifiers

extension SessionRowElement {
    var title: String {
        switch self {
        case .status: "Status"
        case .title: "Title"
        case .space: "Flexible Space"
        case .repository: "Repository"
        case .branch: "Branch"
        case .age: "Age"
        case .lastActivity: "Last activity"
        case .statusText: "Status text"
        case .pullRequest: "Pull request"
        case .flag: "Flag and lock"
        case .contextRing: "Context ring"
        case .harness: "Harness icon"
        }
    }

    var symbol: String {
        switch self {
        case .status: "circle.dotted"
        case .title: "textformat"
        case .space: "arrow.left.and.right"
        case .repository: "folder"
        case .branch: "arrow.triangle.branch"
        case .age: "clock"
        case .lastActivity: "text.bubble"
        case .statusText: "bell.badge"
        case .pullRequest: "arrow.triangle.pull"
        case .flag: "flag"
        case .contextRing: "circle.dashed"
        case .harness: "cpu"
        }
    }
}

extension SessionRowSlot {
    var title: String {
        switch self {
        case .above: "Above the title"
        case .title: "Title line"
        case .below: "Below the title"
        }
    }

    var moveTitle: String {
        switch self {
        case .above: "Move to Line Above"
        case .title: "Move to Title Line"
        case .below: "Move to Line Below"
        }
    }
}

struct SidebarRowEditor: View {
    @AppStorage(SessionRowLayout.key) private var stored = SessionRowLayout.standard.json
    @State private var hover = DropHover.snapshot
    @State private var dragged: String?

    struct DropHover: Equatable {
        let slot: SessionRowSlot?
        let index: Int

        static var snapshot: Self? {
            #if DEBUG
            guard let spec = UserDefaults.standard.string(forKey: "snapshotRowEditorDrag") else { return nil }

            let parts = spec.split(separator: ":")
            guard parts.count == 2, let index = Int(parts[1]) else { return nil }

            return Self(slot: SessionRowSlot(rawValue: String(parts[0])), index: index)
            #else
            nil
            #endif
        }
    }

    static let presets: [(name: String, layout: SessionRowLayout)] = [
        ("Compact", .standard),
        ("Repository above", SessionRowLayout(above: [.repository, .space, .age], title: [.status, .title, .space, .flag, .contextRing, .pullRequest])),
        ("Repository and branch", SessionRowLayout(above: [.repository, .space, .age], title: [.status, .title, .space, .flag, .contextRing, .pullRequest], below: [.branch])),
        ("Activity", SessionRowLayout(title: SessionRowLayout.standard.title, below: [.lastActivity])),
        ("Detailed", SessionRowLayout(above: [.repository, .branch], title: [.status, .title, .space, .statusText, .flag, .contextRing, .pullRequest, .age], below: [.lastActivity])),
    ]

    private var layout: SessionRowLayout { SessionRowLayout(json: stored) }

    var body: some View {
        Section {
            VStack(spacing: 6) {
                RowPreview(isSelected: false)
                RowPreview(isSelected: true)
            }
            .environment(\.sessionRowLayout, layout)
            .padding(.vertical, 4)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(SessionRowSlot.allCases, id: \.self) { slot in
                    ElementWell(title: slot.title, slot: slot, elements: layout.elements(in: slot), hoverIndex: hoverIndex(in: slot), model: wellModel(for: slot))
                }
                ElementWell(title: "Available elements", slot: nil, elements: [.space] + layout.unplaced, hoverIndex: hoverIndex(in: nil), model: wellModel(for: nil))
            }
            HStack {
                Text("Drag elements between lines, or use their context menu. Flexible Space pushes what follows to the trailing edge. In Tasks mode, only Snoozed and Done use this layout. Task headings always use two lines.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restore Defaults") { stored = SessionRowLayout.standard.json }
                    .disabled(layout == .standard)
            }
        } header: {
            Text("Row layout")
        }
        Section {
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: Self.presets.count, by: 2)), id: \.self) { first in
                    GridRow {
                        ForEach(Self.presets[first..<min(first + 2, Self.presets.count)], id: \.name) { preset in
                            PresetCard(name: preset.name, layout: preset.layout, isCurrent: preset.layout == layout) {
                                stored = preset.layout.json
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Examples")
        }
    }

    private func hoverIndex(in slot: SessionRowSlot?) -> Int? {
        hover.flatMap { $0.slot == slot ? $0.index : nil }
    }

    private func wellModel(for slot: SessionRowSlot?) -> ElementWell.Model {
        ElementWell.Model(
            payload: { index, element in slot.map { SessionRowLayout.payload($0, index) } ?? element.rawValue },
            dragStarted: { dragged = $0 },
            hovered: { index in
                if let index { hover = DropHover(slot: slot, index: index) } else if hover?.slot == slot { hover = nil }
            },
            drop: { index in
                defer { dragged = nil }
                guard let dragged else { return false }

                return move(dragged, to: slot, at: index)
            },
            move: { payload, target in move(payload, to: target, at: .max) },
            current: slot
        )
    }

    @discardableResult
    private func move(_ payload: String, to slot: SessionRowSlot?, at index: Int) -> Bool {
        var updated = layout
        guard updated.drop(payload, to: slot, at: index) else { return false }

        stored = updated.json
        return true
    }
}

private struct RowPreview: View {
    let isSelected: Bool

    var body: some View {
        SessionRow(
            session: Self.session,
            projectName: "api",
            live: Self.live,
            watch: nil,
            isOpen: true,
            isLocked: false,
            isUnread: false,
            isFlagged: true,
            context: Self.session.context,
            pullRequest: Self.pullRequest,
            morePullRequests: 0,
            isMorePullRequestsAtLeast: false,
            suggestion: nil,
            issue: nil,
            isArchived: false,
            isSnoozed: false,
            handoff: nil,
            showsLockedNotice: .constant(false)
        )
        .padding(.horizontal, 8)
        .frame(maxWidth: 300, alignment: .leading)
        .background(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .allowsHitTesting(false)
    }

    private static let session = SessionSummary(
        id: "layout-preview",
        cwd: "/Users/dev/acme/api",
        title: "Fix the retry logic in the export job",
        lastActivity: .now.addingTimeInterval(-7200),
        branch: "fix-export-retries",
        context: SessionContext(model: "claude-opus", tokens: 160_000, window: 200_000),
        recap: "Running the export tests"
    )

    private static let live = LiveSession(pid: 0, sessionId: "layout-preview", cwd: "/Users/dev/acme/api", status: "waiting", waitingFor: "Permission prompt")

    private static let pullRequest = PullRequest(number: 4821, url: URL(string: "https://example.com/acme/api/pull/4821")!, title: "Fix export retries", state: .open, checks: .running)
}

private struct PresetCard: View {
    let name: String
    let layout: SessionRowLayout
    let isCurrent: Bool
    let apply: () -> Void

    var body: some View {
        Button(action: apply) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(name)
                        .font(.caption.weight(.medium))
                    Spacer()
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                RowPreview(isSelected: true)
                    .environment(\.sessionRowLayout, layout)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isCurrent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), lineWidth: 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(isCurrent ? "current" : "")
    }
}

struct ElementWell: View {
    struct Model {
        let payload: (Int, SessionRowElement) -> String
        let dragStarted: (String) -> Void
        let hovered: (Int?) -> Void
        let drop: (Int) -> Bool
        let move: (String, SessionRowSlot?) -> Void
        let current: SessionRowSlot?
    }

    let title: String
    let slot: SessionRowSlot?
    let elements: [SessionRowElement]
    let hoverIndex: Int?
    let model: Model
    @State private var frames: [Int: CGRect] = [:]

    private static let caret = -1

    private var ids: [Int] {
        let ids = Array(elements.indices)
        guard slot != nil, let hoverIndex else { return ids }

        return Array(ids[..<min(hoverIndex, ids.count)]) + [Self.caret] + Array(ids[min(hoverIndex, ids.count)...])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                ForEach(ids, id: \.self) { id in
                    if id == Self.caret {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: 3, height: 18)
                            .transition(.opacity)
                    } else {
                        chip(id)
                    }
                }
                if elements.isEmpty, hoverIndex == nil {
                    Text("Drop elements here")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 4)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(.quaternary.opacity(0.3), in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(hoverIndex != nil ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), lineWidth: hoverIndex != nil ? 2 : 1)
            }
            .coordinateSpace(.named(title))
            .onDrop(of: [.plainText], delegate: ChipDropDelegate(index: index(at:), hovered: model.hovered, drop: model.drop))
            .animation(.snappy(duration: 0.18), value: hoverIndex)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func chip(_ index: Int) -> some View {
        let element = elements[index]
        let payload = model.payload(index, element)
        let label = ElementChip(element: element)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(title)) } action: { frame in
                if hoverIndex == nil { frames[index] = frame }
            }
            .accessibilityElement(children: .combine)
        if element.isMovable {
            label
                .onDrag {
                    model.dragStarted(payload)
                    return NSItemProvider(object: payload as NSString)
                }
                .contextMenu {
                    ForEach(SessionRowSlot.allCases, id: \.self) { target in
                        Button(target.moveTitle) { model.move(payload, target) }
                            .disabled(model.current == target)
                    }
                    if model.current != nil {
                        Divider()
                        Button("Remove") { model.move(payload, nil) }
                    }
                }
        } else {
            label
        }
    }

    private func index(at point: CGPoint) -> Int {
        elements.indices.count { index in
            guard let frame = frames[index] else { return false }

            return point.y > frame.maxY || (point.y >= frame.minY && point.x > frame.midX)
        }
    }
}

private struct ElementChip: View {
    let element: SessionRowElement

    var body: some View {
        Label(element.title, systemImage: element.symbol)
            .font(.caption)
            .foregroundStyle(element == .title ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(element == .space || element == .title ? AnyShapeStyle(.clear) : AnyShapeStyle(.quaternary), in: .capsule)
            .overlay {
                if element == .space {
                    Capsule().strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                } else if element == .title {
                    Capsule().strokeBorder(.quaternary)
                }
            }
    }
}

private struct ChipDropDelegate: DropDelegate {
    let index: (CGPoint) -> Int
    let hovered: (Int?) -> Void
    let drop: (Int) -> Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }

    func dropEntered(info: DropInfo) { hovered(index(info.location)) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        hovered(index(info.location))
        return DropProposal(operation: .move)
    }

    func dropExited(info _: DropInfo) { hovered(nil) }

    func performDrop(info: DropInfo) -> Bool {
        let target = index(info.location)
        hovered(nil)
        return drop(target)
    }
}
