import ActivityKit
import SwiftUI
import UIKit

nonisolated struct OverviewActivityAttributes: ActivityAttributes {
    typealias ContentState = LiveActivityState
}

extension LiveActivityState.Phase {
    var label: LocalizedStringKey {
        switch self {
        case .approval, .input: "Needs you"
        case .working: "Working"
        case .shell: "Shell"
        case .done: "Done"
        }
    }

    var color: Color {
        switch self {
        case .approval, .input: .orange
        case .working: .green
        case .shell: .pink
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

    var topPhase: Phase { rows.first?.phase ?? .done }

    var isTopCompacting: Bool { rows.first?.isCompacting == true }

    var firstLink: URL? {
        (rows.first { $0.phase != .done } ?? rows.first).map { RemoteSessionLink.url(for: $0.id) }
    }
}

extension Color {
    static let overviewBackground = Color(uiColor: .systemGray5)
}

struct OverviewStatusGlyph: View {
    static let columnWidth: CGFloat = 18

    let phase: LiveActivityState.Phase
    var isCompacting = false
    @ScaledMetric(relativeTo: .subheadline) private var dotSize = 4
    @ScaledMetric(relativeTo: .subheadline) private var width = Self.columnWidth

    var body: some View {
        Group {
            switch phase {
            case .approval, .input:
                Image(systemName: "exclamationmark.circle")

            case .working:
                HStack(spacing: 1) {
                    ForEach(0..<3) { _ in
                        Circle()
                            .fill(isCompacting ? Color.blue : Color.green)
                            .frame(width: dotSize, height: dotSize)
                    }
                }

            case .shell:
                Image(systemName: "terminal")

            case .done:
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
            }
        }
        .font(.subheadline)
        .foregroundStyle(phase.color)
        .frame(width: width)
        .accessibilityHidden(true)
    }
}

struct OverviewRowView: View {
    let row: LiveActivityState.Row
    @ScaledMetric(relativeTo: .subheadline) private var glyphWidth = OverviewStatusGlyph.columnWidth
    @ScaledMetric(relativeTo: .caption) private var timerWidth = 52

    var body: some View {
        let needsYou = row.phase == .approval || row.phase == .input
        let titleColor = row.phase == .done ? Color.secondary : Color.primary

        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                OverviewStatusGlyph(phase: row.phase, isCompacting: row.isCompacting == true)
                HStack(spacing: 6) {
                    Text(verbatim: row.title)
                        .font(.subheadline.weight(needsYou ? .medium : .regular))
                        .foregroundStyle(titleColor)
                        .lineLimit(1, reservesSpace: true)
                    Text(verbatim: row.repo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let since = row.since {
                    Text(timerInterval: since...since.addingTimeInterval(86_400), pauseTime: nil, countsDown: false, showsHours: false)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .multilineTextAlignment(.trailing)
                        .frame(width: timerWidth, alignment: .trailing)
                }
            }

            Group {
                if let step = row.step {
                    Text(verbatim: step)
                } else {
                    Text(row.phase.label)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1, reservesSpace: true)
            .padding(.leading, glyphWidth + 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [row.title, row.repo, row.step].compactMap(\.self).joined(separator: ", ")))
        .accessibilityValue(row.isCompacting == true ? Text("Compacting") : Text(row.phase.label))
    }
}

struct OverviewRows: View {
    let state: LiveActivityState
    var isStale = false
    var spacing: CGFloat = 4
    var limit = LiveActivityState.maxRows

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(state.rows.prefix(limit)) { row in
                Link(destination: RemoteSessionLink.url(for: row.id)) {
                    OverviewRowView(row: row)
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
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

struct OverviewHeader: View {
    let state: LiveActivityState
    var isStale = false

    var body: some View {
        HStack(spacing: 8) {
            OverviewStatusGlyph(phase: state.topPhase, isCompacting: state.isTopCompacting)
            OverviewHeadline(state: state)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let detail = state.detail {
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
        VStack(alignment: .leading, spacing: 8) {
            OverviewHeader(state: state, isStale: isStale)
            OverviewRows(state: state, isStale: isStale, spacing: 6)
            if let updatedAt = state.updatedAt {
                OverviewUpdatedCaption(updatedAt: updatedAt)
            }
        }
        .padding(14)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

struct OverviewCompactLeading: View {
    let state: LiveActivityState

    var body: some View {
        OverviewStatusGlyph(phase: state.topPhase, isCompacting: state.isTopCompacting)
    }
}

struct OverviewCompactTrailing: View {
    let state: LiveActivityState

    var body: some View {
        HStack(spacing: 3) {
            if state.active == 0 {
                Image(systemName: "checkmark")
            } else {
                Text(String(state.attention > 0 ? state.attention : state.active))
                    .monospacedDigit()
            }
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(state.topPhase.color)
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
        .foregroundStyle(state.topPhase.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: state.summary))
    }
}

struct OverviewExpandedLeading: View {
    let state: LiveActivityState

    var body: some View {
        OverviewStatusGlyph(phase: state.topPhase, isCompacting: state.isTopCompacting)
            .padding(.leading, 8)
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
            OverviewRows(state: state, isStale: isStale, limit: 2)
            if let updatedAt = state.updatedAt {
                OverviewUpdatedCaption(updatedAt: updatedAt)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }
}
