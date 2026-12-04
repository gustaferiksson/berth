import ActivityKit
import SwiftUI
import UIKit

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

    var tint: Color { active == 0 ? .secondary : attention > 0 ? .orange : .green }

    var headerTint: Color { attention > 0 ? .orange : .secondary }

    var firstLink: URL? {
        (rows.first { $0.phase != .done } ?? rows.first).map { RemoteSessionLink.url(for: $0.id) }
    }
}

extension Color {
    static let overviewBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.17, green: 0.17, blue: 0.19, alpha: 1) : .systemGray5
    })
}

enum OverviewDensity {
    case compact, roomy
}

struct OverviewRowView: View {
    let row: LiveActivityState.Row
    var density = OverviewDensity.compact
    @ScaledMetric(relativeTo: .body) private var roomyGlyphWidth = 24
    @ScaledMetric(relativeTo: .subheadline) private var compactGlyphWidth = 18
    var body: some View {
        let needsYou = row.phase == .approval || row.phase == .input
        let titleColor = row.phase == .done ? Color.secondary : Color.primary

        let isRoomy = density == .roomy

        HStack(spacing: isRoomy ? 10 : 8) {
            Image(systemName: row.phase.symbol)
                .font(isRoomy ? .body : .subheadline)
                .foregroundStyle(row.phase.color)
                .frame(width: isRoomy ? roomyGlyphWidth : compactGlyphWidth)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                Text(verbatim: row.title)
                    .font((isRoomy ? Font.body : .subheadline).weight(needsYou ? .medium : .regular))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                Text(verbatim: row.repo)
                    .font(isRoomy ? .footnote : .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(row.title), \(row.repo)"))
        .accessibilityValue(Text(row.phase.label))
    }
}

struct OverviewRows: View {
    let state: LiveActivityState
    var isStale = false
    var density = OverviewDensity.compact

    var body: some View {
        VStack(alignment: .leading, spacing: density == .roomy ? 8 : 4) {
            ForEach(state.rows) { row in
                Link(destination: RemoteSessionLink.url(for: row.id)) {
                    OverviewRowView(row: row, density: density)
                }
            }
        }
        .opacity(isStale ? 0.7 : 1)
    }
}

struct OverviewHeadline: View {
    let state: LiveActivityState

    var body: some View {
        Text(verbatim: state.headline)
            .foregroundStyle(state.attention > 0 ? Color.orange : .primary)
    }
}

struct OverviewUpdatedCaption: View {
    let updatedAt: Date

    var body: some View {
        Text("Updated \(updatedAt, style: .time)")
    }
}

struct OverviewHeader: View {
    let state: LiveActivityState
    var isStale = false
    var density = OverviewDensity.compact

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(state.headerTint)
                .accessibilityHidden(true)
            OverviewHeadline(state: state)
                .font((density == .roomy ? Font.headline : .subheadline).weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            if isStale, let updatedAt = state.updatedAt {
                OverviewUpdatedCaption(updatedAt: updatedAt)
            } else if let detail = state.detail {
                Text(verbatim: detail)
            } else {
                Text("Berth")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .opacity(isStale ? 0.7 : 1)
    }
}

struct OverviewLockScreenView: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            OverviewHeader(state: state, isStale: isStale, density: .roomy)
            OverviewRows(state: state, isStale: isStale, density: .roomy)
        }
        .padding(16)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

struct OverviewCompactLeading: View {
    let state: LiveActivityState

    var body: some View {
        Image(systemName: "terminal.fill")
            .foregroundStyle(state.headerTint)
            .accessibilityHidden(true)
    }
}

struct OverviewCompactTrailing: View {
    let state: LiveActivityState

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
        .foregroundStyle(state.tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: state.summary))
    }
}

struct OverviewMinimal: View {
    let state: LiveActivityState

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
        .foregroundStyle(state.tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: state.summary))
    }
}

struct OverviewExpandedLeading: View {
    let state: LiveActivityState

    var body: some View {
        Image(systemName: "terminal.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(state.headerTint)
            .padding(.leading, 8)
            .accessibilityLabel("Berth")
    }
}

struct OverviewExpandedTrailing: View {
    let state: LiveActivityState

    var body: some View {
        OverviewHeadline(state: state)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 8)
    }
}

struct OverviewExpandedBottom: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            OverviewRows(state: state, isStale: isStale)
            if isStale, let updatedAt = state.updatedAt {
                OverviewUpdatedCaption(updatedAt: updatedAt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }
}
