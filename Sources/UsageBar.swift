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
    @AppStorage(UsageMeterStyle.key) private var style = UsageMeterStyle.doubleRings
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsPercentages = true
    @AppStorage("showsWeeklyUsageDivisions") private var showsWeeklyDivisions = false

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
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                Color.clear.frame(width: 12, height: 0)
                Text("Session").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                Text(UsageGroup.longWindowTitle(in: groups)).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(theme.secondary)
            .accessibilityHidden(true)

            ForEach(groups) { group in
                let opacity = group.staleSince == nil ? 1.0 : 0.5
                GridRow(alignment: .center) {
                    logo(for: group.kind, size: 12)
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
        return HStack(spacing: 4) {
            UsageTrack(window: window, now: now)
            if showsPercentages {
                Text("\(window.usedPercent)%")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(UsageTrack.aheadTint(window, now: now, theme: theme) ?? theme.secondary)
                    .frame(width: 32, alignment: .trailing)
            }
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
                ring(group.week, radius: 23.5, at: now)
                ring(group.session, radius: 16, at: now)
                logo(for: group.kind, size: 9)
            }
            .frame(width: 52, height: 52)

            if showsPercentages {
                HStack(spacing: 3) {
                    ForEach(windows.enumerated(), id: \.offset) { index, window in
                        if index > 0 { Text("·") }
                        Text("\(window.usedPercent)%")
                            .foregroundStyle(UsageTrack.aheadTint(window, now: now, theme: theme) ?? theme.secondary)
                    }
                }
                .font(.system(size: 11))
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
        let lineWidth: CGFloat = 5
        let halfGap = 1 / (4 * .pi * radius)

        return ZStack {
            if window == nil {
                Circle().stroke(theme.foreground.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
            } else {
                Circle().stroke(theme.foreground.opacity(0.14), lineWidth: lineWidth)
            }
            if pace > 0 {
                Circle()
                    .trim(from: 0, to: pace)
                    .stroke(theme.foreground.opacity(0.3), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
            if let window, window.used > 0 {
                let fill = UsageTrack.fill(for: window, at: now, theme: theme, neutral: Color.primary.opacity(0.92))
                let dim = window.isAhead(at: now) ? 0.45 : 1
                let end = min((1 + window.used) / 2, 1)
                let split = min(max(pace, 0), end)
                Circle()
                    .trim(from: 0, to: window.used)
                    .stroke(
                        AngularGradient(stops: [
                            .init(color: fill.opacity(dim), location: 0),
                            .init(color: fill.opacity(dim), location: split),
                            .init(color: fill, location: split),
                            .init(color: fill, location: end),
                            .init(color: fill.opacity(dim), location: end),
                        ], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
            }
        }
        .mask {
            ZStack {
                Circle().stroke(lineWidth: lineWidth + 2)
                ForEach(showsWeeklyDivisions ? window?.dayDividers ?? [] : [], id: \.self) { position in
                    Circle()
                        .trim(from: position - halfGap, to: position + halfGap)
                        .stroke(lineWidth: lineWidth + 2)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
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

    private var hours: Int { Int((window.length / 3600).rounded()) }

    static func aheadTint(_ window: UsageWindow, now: Date, theme: GhosttyTheme) -> Color? {
        guard window.isAhead(at: now) else { return nil }

        return window.severity(at: now) == .critical ? theme.closed : theme.needsYou
    }

    static func fill(for window: UsageWindow, at now: Date, theme: GhosttyTheme, neutral: Color) -> Color {
        if let tint = aheadTint(window, now: now, theme: theme) { return tint }

        return switch window.severity(at: now) {
        case .normal: neutral
        case .warning: theme.needsYou
        case .critical: theme.closed
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Color(theme.foreground.opacity(0.14))
                if showsSessionDivisions, window.length < 2 * 86_400, hours > 1 {
                    ForEach(1..<hours, id: \.self) { slot in
                        Rectangle()
                            .fill(theme.foreground.opacity(0.18))
                            .frame(width: 1)
                            .offset(x: width * Double(slot) / Double(hours) - 0.5)
                    }
                }
                Rectangle()
                    .fill(Self.fill(for: window, at: now, theme: theme, neutral: Color.primary.opacity(0.92)))
                    .frame(width: width * window.used)
                if window.pace(at: now) > 0 {
                    Capsule()
                        .fill(theme.foreground)
                        .frame(width: 1.5, height: 10)
                        .offset(x: min(width * window.pace(at: now), width - 1.5))
                }
            }
            .clipShape(.capsule)
            .mask {
                ZStack(alignment: .leading) {
                    Rectangle()
                    ForEach(showsWeeklyDivisions ? window.dayDividers : [], id: \.self) { position in
                        Rectangle()
                            .frame(width: 0.75)
                            .offset(x: width * position - 0.375)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }
        }
        .frame(height: 10)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }
}
