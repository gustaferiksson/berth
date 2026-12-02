import ActivityKit
import SwiftUI

nonisolated struct OverviewActivityAttributes: ActivityAttributes {
    typealias ContentState = LiveActivityState
}

extension LiveActivityState.Phase {
    var label: LocalizedStringKey {
        switch self {
        case .approval: "Approval"
        case .input: "Input"
        case .working: "Working"
        case .done: "Done"
        }
    }

    var symbol: String {
        switch self {
        case .approval: "exclamationmark.circle.fill"
        case .input: "ellipsis.bubble.fill"
        case .working: "circle.fill"
        case .done: "checkmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .approval, .input: .orange
        case .working: .green
        case .done: .secondary
        }
    }
}

extension LiveActivityState {
    var working: Int { active - attention }

    var headline: String {
        if attention > 0 { return attention == 1 ? String(localized: "1 needs you") : String(localized: "\(String(attention)) need you") }
        if active > 0 { return String(localized: "\(String(active)) working") }
        return String(localized: "All done")
    }

    var detail: String? {
        attention > 0 && working > 0 ? String(localized: "\(String(working)) working") : nil
    }

    var summary: String { [headline, detail].compactMap(\.self).joined(separator: ", ") }

    func tint(isStale: Bool) -> Color { isStale || active == 0 ? .secondary : attention > 0 ? .orange : .green }

    func headerTint(isStale: Bool) -> Color { attention > 0 && !isStale ? .orange : .secondary }

    var firstLink: URL? {
        (rows.first { $0.phase != .done } ?? rows.first).map { RemoteSessionLink.url(for: $0.id) }
    }
}

struct OverviewRowView: View {
    let row: LiveActivityState.Row
    var isStale = false

    @ScaledMetric(relativeTo: .subheadline) private var glyphWidth = 18
    @ScaledMetric(relativeTo: .caption) private var labelWidth = 56
    var body: some View {
        let needsYou = row.phase == .approval || row.phase == .input
        let tint = isStale ? Color.secondary : row.phase.color
        let labelColor = isStale || !needsYou ? Color.secondary : row.phase.color
        let titleColor = isStale || row.phase == .done ? Color.secondary : Color.primary

        HStack(spacing: 8) {
            Image(systemName: row.phase.symbol)
                .font(row.phase == .working ? .caption2 : .subheadline)
                .foregroundStyle(tint)
                .frame(width: glyphWidth)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                Text(verbatim: row.title)
                    .font(.subheadline.weight(needsYou ? .medium : .regular))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                Text(verbatim: row.repo)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.phase.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(labelColor)
                .frame(minWidth: labelWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(row.title), \(row.repo)"))
        .accessibilityValue(Text(row.phase.label))
    }
}

struct OverviewRows: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(state.rows) { row in
                Link(destination: RemoteSessionLink.url(for: row.id)) {
                    OverviewRowView(row: row, isStale: isStale)
                }
            }
        }
    }
}

struct OverviewHeadline: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        if isStale {
            Text("Not updating")
                .foregroundStyle(.secondary)
        } else {
            Text(verbatim: state.headline)
                .foregroundStyle(state.attention > 0 ? Color.orange : .primary)
        }
    }
}

struct OverviewHeader: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isStale ? "wifi.exclamationmark" : "terminal.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(state.headerTint(isStale: isStale))
                .accessibilityHidden(true)
            OverviewHeadline(state: state, isStale: isStale)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 8)
            if isStale {
                Text("Open Berth Remote")
            } else if let detail = state.detail {
                Text(verbatim: detail)
            } else {
                Text("Berth")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
    }
}

struct OverviewLockScreenView: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            OverviewHeader(state: state, isStale: isStale)
            OverviewRows(state: state, isStale: isStale)
        }
        .padding(14)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

struct OverviewCompactLeading: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        Image(systemName: "terminal.fill")
            .foregroundStyle(state.headerTint(isStale: isStale))
            .accessibilityHidden(true)
    }
}

struct OverviewCompactTrailing: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        HStack(spacing: 3) {
            if state.active == 0 {
                Image(systemName: "checkmark")
            } else {
                if state.attention > 0 {
                    Image(systemName: "exclamationmark.circle.fill")
                        .imageScale(.small)
                }
                Text(String(state.attention > 0 ? state.attention : state.active))
                    .monospacedDigit()
            }
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(state.tint(isStale: isStale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: state.summary))
    }
}

struct OverviewMinimal: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        Group {
            if state.active == 0 {
                Image(systemName: "checkmark")
            } else {
                Text(String(state.attention > 0 ? state.attention : state.active))
                    .monospacedDigit()
            }
        }
        .font(.body.weight(.bold))
        .foregroundStyle(state.tint(isStale: isStale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: state.summary))
    }
}

struct OverviewExpandedLeading: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        Label {
            Text("Berth")
                .font(.subheadline.weight(.semibold))
        } icon: {
            Image(systemName: "terminal.fill")
                .foregroundStyle(state.headerTint(isStale: isStale))
        }
    }
}

struct OverviewExpandedTrailing: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        OverviewHeadline(state: state, isStale: isStale)
            .font(.headline)
            .lineLimit(1)
    }
}
