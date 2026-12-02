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

    var color: Color {
        switch self {
        case .approval: .orange
        case .input: .purple
        case .working: .green
        case .done: .blue
        }
    }
}

extension LiveActivityState {
    var summary: String {
        guard active > 0 else { return String(localized: "All done") }

        let agents = active == 1 ? String(localized: "1 active agent") : String(localized: "\(String(active)) active agents")
        guard attention > 0 else { return agents }

        return agents + " · " + (attention == 1 ? String(localized: "1 needs attention") : String(localized: "\(String(attention)) need attention"))
    }

    var firstLink: URL? {
        (rows.first { $0.phase != .done } ?? rows.first).map { RemoteSessionLink.url(for: $0.id) }
    }
}

struct OverviewRowView: View {
    let row: LiveActivityState.Row
    var isStale = false

    var body: some View {
        HStack(spacing: 6) {
            Text(row.title)
                .font(.subheadline)
                .lineLimit(1)
            Text(row.repo)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(-1)
            Spacer(minLength: 4)
            Text(row.phase.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isStale ? Color.secondary : row.phase.color)
        }
        .accessibilityElement(children: .combine)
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

struct OverviewLockScreenView: View {
    let state: LiveActivityState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Berth")
                    .font(.footnote.weight(.bold))
                Spacer(minLength: 8)
                OverviewSummary(state: state, isStale: isStale)
            }
            OverviewRows(state: state, isStale: isStale)
        }
        .padding()
        .opacity(isStale ? 0.6 : 1)
    }
}

struct OverviewSummary: View {
    let state: LiveActivityState
    let isStale: Bool

    var body: some View {
        Group {
            if isStale {
                Text("Not updating, open Berth Remote")
            } else {
                Text(state.summary)
            }
        }
        .font(.footnote)
        .foregroundStyle(!isStale && state.attention > 0 ? Color.orange : .secondary)
        .lineLimit(1)
    }
}

struct OverviewCompactTrailing: View {
    let state: LiveActivityState

    var body: some View {
        if state.attention > 0 {
            Label(String(state.attention), systemImage: "exclamationmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.orange)
        } else {
            Text(String(state.active))
                .foregroundStyle(state.active > 0 ? .green : .blue)
        }
    }
}
