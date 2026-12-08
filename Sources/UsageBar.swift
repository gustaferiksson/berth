import BerthCore
import SwiftUI

enum UsageMeterStyle: String {
    case barGrid = "grid"
    case doubleRings = "rings"

    static let key = "usageMeterStyle"
    static let showsPercentagesKey = "showsUsagePercentages"
}

struct UsageBar: View {
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @AppStorage(PlanUsageFetch.enabledKey) private var showsPlanUsage = false
    @AppStorage(GeneralSettings.codexKey) private var isCodexEnabled = false
    @AppStorage(GeneralSettings.antigravityKey) private var isAntigravityEnabled = false
    @AppStorage(UsageMeterStyle.key) private var style = UsageMeterStyle.barGrid
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsPercentages = true

    var body: some View {
        if showsPlanUsage {
            TimelineView(.everyMinute) { timeline in
                let groups = UsageGroup.groups(
                    claude: store.planUsage,
                    codex: isCodexEnabled ? store.codexUsage : nil,
                    antigravity: isAntigravityEnabled ? store.antigravityUsage : nil,
                    at: timeline.date
                )
                if !groups.isEmpty {
                    meter(groups, at: timeline.date)
                }
            }
        }
    }

    private func meter(_ groups: [UsageGroup], at now: Date) -> some View {
        let content = Group {
            switch style {
            case .barGrid:
                grid(groups, at: now)
            case .doubleRings:
                HStack(spacing: 8) {
                    ForEach(groups) { group in
                        chip(group, at: now)
                    }
                }
            }
        }

        return Button { store.isStatsRequested = true } label: {
            content.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Plan usage")
        .accessibilityHint("Opens Stats")
        .accessibilityChildren { content }
        .contextMenu {
            Picker("Style", selection: $style) {
                Text("Grid").tag(UsageMeterStyle.barGrid)
                Text("Rings").tag(UsageMeterStyle.doubleRings)
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Show Percentages", isOn: $showsPercentages)
            Divider()
            Button("Open Stats") { store.isStatsRequested = true }
        }
    }

    private func grid(_ groups: [UsageGroup], at now: Date) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
            GridRow {
                Color.clear.frame(width: 12, height: 0)
                Text("Session").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                Text("Week").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(theme.secondary)
            .accessibilityHidden(true)

            ForEach(groups) { group in
                let opacity = group.staleSince == nil ? 1.0 : 0.5
                GridRow(alignment: .bottom) {
                    logo(for: group.kind, size: 12)
                        .alignmentGuide(.bottom) { $0[VerticalAlignment.center] + 5 }
                        .opacity(opacity)

                    ForEach(0..<2, id: \.self) { index in
                        if let window = index == 0 ? group.session : group.week {
                            cell(window, in: group, at: now)
                                .opacity(opacity)
                        } else {
                            Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 10)
                        }
                    }
                }
            }
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func cell(_ window: UsageWindow, in group: UsageGroup, at now: Date) -> some View {
        let details = usageDetails(for: group, window: window, at: now)
        return VStack(alignment: .trailing, spacing: 2) {
            if showsPercentages {
                Text("\(window.usedPercent)%")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(UsageTrack.aheadTint(window, now: now, theme: theme) ?? theme.secondary)
            }
            UsageTrack(window: window, now: now)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        .help(details.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.name) \(window.title)")
        .accessibilityValue(details.value)
    }

    private func chip(_ group: UsageGroup, at now: Date) -> some View {
        let windows = [group.session, group.week].compactMap(\.self)
        let details = usageDetails(for: group, at: now)
        return VStack(spacing: 5) {
            ZStack {
                ring(group.week, radius: 19, at: now)
                ring(group.session, radius: 13.5, at: now)
                logo(for: group.kind, size: 11)
            }
            .frame(width: 44, height: 44)

            if showsPercentages {
                HStack(spacing: 3) {
                    ForEach(windows.enumerated(), id: \.offset) { index, window in
                        if index > 0 { Text("·") }
                        Text("\(window.usedPercent)%")
                            .foregroundStyle(UsageTrack.aheadTint(window, now: now, theme: theme) ?? theme.secondary)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(theme.secondary)
            }
        }
        .opacity(group.staleSince == nil ? 1 : 0.5)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(minWidth: 0, maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .help(details.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.name)
        .accessibilityValue(details.value)
    }

    private func ring(_ window: UsageWindow?, radius: CGFloat, at now: Date) -> some View {
        let pace = window?.pace(at: now) ?? 0
        let fill: Color = switch window?.severity(at: now) ?? .normal {
        case .normal: theme.foreground.opacity(0.55)
        case .warning: theme.needsYou
        case .critical: theme.closed
        }

        return ZStack {
            Circle().stroke(theme.foreground.opacity(0.14), lineWidth: 3.5)
            if pace > 0 {
                Circle()
                    .trim(from: 0, to: pace)
                    .stroke(theme.foreground.opacity(0.3), lineWidth: 3.5)
            }
            if let window, window.used > 0 {
                Circle()
                    .trim(from: 0, to: window.used)
                    .stroke(fill, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            }
            if pace > 0 {
                ZStack {
                    Capsule()
                        .fill(theme.foreground)
                        .frame(width: 8, height: 1.5)
                        .offset(x: radius)
                }
                .frame(width: 2 * radius, height: 2 * radius)
                .rotationEffect(.degrees(pace * 360))
            }
        }
        .frame(width: 2 * radius, height: 2 * radius)
        .rotationEffect(.degrees(-90))
    }

    private func logo(for kind: UsageGroup.Kind, size: CGFloat) -> some View {
        let asset = switch kind {
        case .claude: Harness.claude.asset
        case .codex: Harness.codex.asset
        case .antigravity: Harness.antigravity.asset
        }

        return Image(asset)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(theme.secondary)
            .accessibilityHidden(true)
    }

    private func usageDetails(for group: UsageGroup, window: UsageWindow? = nil, at now: Date) -> (help: String, value: String) {
        let windows = window.map { [$0] } ?? [group.session, group.week].compactMap(\.self)
        let model = group.subtitle.map { "\($0) · " } ?? ""
        let summaries = windows.map { window in
            let summary = window.summary(at: now, harness: group.name)
            let pace = window.isAhead(at: now) ? ", ahead of pace" : ""
            return (title: window.title, summary: "\(model)\(summary)\(pace)")
        }

        let primary = summaries.map { "\(group.name) \($0.title) · \($0.summary)" }
        let otherModels = group.alsoTracked.flatMap { model in
            model.windows.map { "\(model.name) \($0.title) · \($0.summary(at: now, harness: group.name))" }
        }
        let lastReported = group.staleSince.map { ". Last reported \($0.formatted(.relative(presentation: .named)))" } ?? ""
        let value = summaries.map { window == nil ? "\($0.title) · \($0.summary)" : $0.summary }.joined(separator: ". ")
        return ((primary + otherModels).joined(separator: "\n") + lastReported, value + lastReported)
    }
}

struct UsageTrack: View {
    @Environment(\.ghosttyTheme) private var theme

    let window: UsageWindow
    let now: Date

    @AppStorage("showsSessionUsageDivisions") private var showsSessionDivisions = false
    @AppStorage("showsWeeklyUsageDivisions") private var showsWeeklyDivisions = false
    @State private var width = 0.0

    private var isWeekly: Bool { window.length >= 2 * 86_400 }

    private var divisions: Int {
        Int((window.length / (isWeekly ? 86_400 : 3600)).rounded())
    }

    static func aheadTint(_ window: UsageWindow, now: Date, theme: GhosttyTheme) -> Color? {
        guard window.isAhead(at: now) else { return nil }

        return window.severity(at: now) == .critical ? theme.closed : theme.needsYou
    }

    private var fill: Color {
        switch window.severity(at: now) {
        case .normal: theme.foreground.opacity(0.55)
        case .warning: theme.needsYou
        case .critical: theme.closed
        }
    }

    private var isOvershootOnly: Bool {
        window.isAhead(at: now) && window.severity(at: now) == .normal
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Color(theme.foreground.opacity(0.14))
                if isWeekly ? showsWeeklyDivisions : showsSessionDivisions, divisions > 1 {
                    ForEach(1..<divisions, id: \.self) { slot in
                        Rectangle()
                            .fill(theme.foreground.opacity(0.18))
                            .frame(width: 1)
                            .offset(x: width * Double(slot) / Double(divisions) - 0.5)
                    }
                }
                Rectangle()
                    .fill(fill)
                    .frame(width: width * (isOvershootOnly ? window.pace(at: now) : window.used))
                if isOvershootOnly {
                    Rectangle()
                        .fill(theme.needsYou.opacity(0.7))
                        .frame(width: width * (window.used - window.pace(at: now)))
                        .offset(x: width * window.pace(at: now))
                }
                if window.pace(at: now) > 0 {
                    Capsule()
                        .fill(theme.foreground)
                        .frame(width: 1.5, height: 10)
                        .offset(x: min(width * window.pace(at: now), width - 1.5))
                }
            }
            .clipShape(.capsule)
        }
        .frame(height: 10)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }
}
