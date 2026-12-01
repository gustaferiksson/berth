import BerthCore
import SwiftUI

extension SessionRowElement {
    var title: String {
        switch self {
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
    @State private var target: SessionRowSlot?
    @State private var isTargetingPalette = false

    static let presets: [(name: String, layout: SessionRowLayout)] = [
        ("Compact", .standard),
        ("Repository above", SessionRowLayout(above: [.repository, .age], title: [.flag, .contextRing, .pullRequest])),
        ("Repository and branch", SessionRowLayout(above: [.repository, .age], title: [.flag, .contextRing, .pullRequest], below: [.branch])),
        ("Activity", SessionRowLayout(title: SessionRowLayout.standard.title, below: [.lastActivity])),
        ("Detailed", SessionRowLayout(above: [.repository, .branch], title: [.statusText, .flag, .contextRing, .pullRequest, .age], below: [.lastActivity])),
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
                well(.above)
                well(.title, leading: "Status dot and title")
                well(.below)
                palette
            }
            HStack {
                Text("Drag elements between lines, or use their context menu. Every row is as tall as the layout, so a line with nothing to show stays blank.")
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

    private func well(_ slot: SessionRowSlot, leading: String? = nil) -> some View {
        ElementWell(title: slot.title, elements: layout.elements(in: slot), leading: leading, isTargeted: target == slot) { payload, element in
            move(payload, to: slot, before: element)
        } onTarget: { isTargeted in
            if isTargeted { target = slot } else if target == slot { target = nil }
        } menu: { element in
            menu(for: element)
        }
    }

    private var palette: some View {
        ElementWell(title: "Available elements", elements: layout.unplaced, leading: nil, isTargeted: isTargetingPalette) { payload, element in
            move(payload, to: nil, before: element)
        } onTarget: { isTargeted in
            isTargetingPalette = isTargeted
        } menu: { element in
            menu(for: element)
        }
    }

    @ViewBuilder
    private func menu(for element: SessionRowElement) -> some View {
        let current = layout.slot(of: element)
        ForEach(SessionRowSlot.allCases, id: \.self) { slot in
            Button(slot.moveTitle) { move(element.rawValue, to: slot, before: nil) }
                .disabled(current == slot)
        }
        if current != nil {
            Divider()
            Button("Remove") { move(element.rawValue, to: nil, before: nil) }
        }
    }

    @discardableResult
    private func move(_ payload: String, to slot: SessionRowSlot?, before element: SessionRowElement?) -> Bool {
        var updated = layout
        guard updated.drop(payload, to: slot, before: element) else { return false }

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
            hasBackgroundShell: false,
            isUnread: false,
            isFlagged: true,
            context: Self.session.context,
            pullRequest: Self.pullRequest,
            morePullRequests: 0,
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

private struct ElementWell<Menu: View>: View {
    let title: String
    let elements: [SessionRowElement]
    let leading: String?
    let isTargeted: Bool
    let drop: (String, SessionRowElement?) -> Bool
    let onTarget: (Bool) -> Void
    @ViewBuilder let menu: (SessionRowElement) -> Menu

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                if let leading {
                    Text(leading)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(.quaternary))
                }
                ForEach(elements, id: \.self) { element in
                    Label(element.title, systemImage: element.symbol)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: .capsule)
                        .draggable(element.rawValue)
                        .dropDestination(for: String.self, action: { items, _ in
                            items.first.map { drop($0, element) } ?? false
                        }, isTargeted: { _ in })
                        .contextMenu { menu(element) }
                        .accessibilityElement(children: .combine)
                }
                if elements.isEmpty, leading == nil {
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
                    .strokeBorder(isTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), lineWidth: isTargeted ? 2 : 1)
            }
            .dropDestination(for: String.self) { items, _ in
                items.first.map { drop($0, nil) } ?? false
            } isTargeted: { onTarget($0) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
