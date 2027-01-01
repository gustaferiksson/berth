import SwiftUI

enum UsageMeterStyle: String {
    case grid
    case rings

    static let key = "usageMeterStyle"
    static let showsPercentagesKey = "showsUsagePercentages"
}

extension RemoteMacs {
    func usageGroups(at now: Date) -> [UsageGroup] {
        let ordered = [primary].compactMap(\.self) + clients
        let claude = ordered.first { $0.state == .connected && $0.usage != nil } ?? ordered.first { $0.usage != nil }
        let codex = clients.compactMap(\.codexUsage).max { $0.recordedAt < $1.recordedAt }
        let antigravity = clients.compactMap(\.antigravityUsage).max { $0.recordedAt < $1.recordedAt }
        return UsageGroup.groups(claude: claude?.usage, codex: codex, antigravity: antigravity, at: now)
    }
}

struct UsageCard: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(UsageMeterStyle.key) private var style = UsageMeterStyle.rings
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsPercentages = true
    @ScaledMetric(relativeTo: .caption) private var percentageWidth = 32.0

    let open: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            let groups = macs.usageGroups(at: now)
            let content = Group {
                switch style {
                case .grid:
                    grid(groups, at: now)
                case .rings:
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        ForEach(groups) { group in
                            chip(group, at: now)
                        }
                    }
                }
            }

            Button(action: open) {
                content.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Plan Usage")
            .accessibilityHint("Shows plan usage details")
            .accessibilityChildren { content }
            .contextMenu {
                Picker("Usage Meter Style", selection: $style) {
                    Text("Grid").tag(UsageMeterStyle.grid)
                    Text("Rings").tag(UsageMeterStyle.rings)
                }
                .pickerStyle(.inline)
                Toggle("Show Percentages", isOn: $showsPercentages)
            }
        }
    }

    private func grid(_ groups: [UsageGroup], at now: Date) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Color.clear.frame(width: 16, height: 0)
                Text("Session").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                Text(UsageGroup.longWindowTitle(in: groups)).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            ForEach(groups) { group in
                GridRow(alignment: .center) {
                    UsageLogo(kind: group.kind, size: 16)

                    ForEach(0..<2, id: \.self) { column in
                        if let window = column == 0 ? group.session : group.week {
                            HStack(spacing: 4) {
                                if showsPercentages {
                                    Text("\(window.usedPercent)%")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(UsageTrack.aheadTint(window, now: now) ?? .secondary)
                                        .frame(width: percentageWidth, alignment: .leading)
                                }
                                UsageTrack(window: window, now: now)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(group.name) \(window.title)")
                            .accessibilityValue(group.spoken(window, at: now))
                        } else {
                            Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: UsageTrack.height)
                        }
                    }
                }
                .opacity(group.staleSince == nil ? 1 : 0.5)
            }
        }
    }

    private func chip(_ group: UsageGroup, at now: Date) -> some View {
        let windows = [group.session, group.week].compactMap(\.self)
        return VStack(spacing: 5) {
            ZStack {
                UsageRing(window: group.week, radius: 23.5, now: now)
                UsageRing(window: group.session, radius: 16, now: now)
                UsageLogo(kind: group.kind, size: 12)
            }
            .frame(width: 52, height: 52)

            if showsPercentages {
                HStack(spacing: 8) {
                    ForEach(windows) { window in
                        VStack(spacing: 0) {
                            Text("\(window.usedPercent)%")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(UsageTrack.aheadTint(window, now: now) ?? .secondary)
                            Text(window.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .opacity(group.staleSince == nil ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.name)
        .accessibilityValue(group.spoken(at: now))
    }
}

private struct UsageLogo: View {
    let kind: UsageGroup.Kind
    let size: CGFloat

    var body: some View {
        let asset = switch kind {
        case .claude: "HarnessClaude"
        case .codex: "HarnessCodex"
        case .antigravity: "HarnessAntigravity"
        }

        Image(asset)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(Color(SyntaxPalette.agent(asset)))
            .accessibilityHidden(true)
    }
}

private struct UsageRing: View {
    let window: UsageWindow?
    let radius: CGFloat
    let now: Date

    var body: some View {
        let pace = window?.pace(at: now) ?? 0
        let lineWidth: CGFloat = 5
        let halfTick = 1 / (4 * .pi * radius)

        ZStack {
            if window == nil {
                Circle().stroke(.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
            } else {
                Circle().stroke(.primary.opacity(0.14), lineWidth: lineWidth)
            }
            ForEach(window?.dayDividers ?? [], id: \.self) { position in
                Circle()
                    .trim(from: position - halfTick, to: position + halfTick)
                    .stroke(.primary.opacity(UsageTrack.dividerOpacity), lineWidth: lineWidth)
            }
            if pace > 0 {
                Circle()
                    .trim(from: 0, to: pace)
                    .stroke(.primary.opacity(0.3), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
            if let window, window.used > 0 {
                let fill = UsageTrack.fill(for: window, at: now, neutral: .primary.opacity(0.92))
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
        .frame(width: 2 * radius, height: 2 * radius)
        .rotationEffect(.degrees(-90))
    }
}

extension UsageGroup {
    func spoken(_ window: UsageWindow? = nil, at now: Date, modelName: String? = nil) -> String {
        let windows = window.map { [$0] } ?? windows
        let model = (modelName ?? subtitle).map { "\($0). " } ?? ""
        let current = windows.map { usage in
            let title = window == nil ? "\(usage.title). " : ""
            let pace = usage.isAhead(at: now) ? ", ahead of pace" : ""
            return "\(title)\(usage.summary(at: now, harness: name))\(pace)"
        }.joined(separator: ". ")
        let lastReported = staleSince.map { ". Last reported \($0.formatted(.relative(presentation: .named)))" } ?? ""
        return model + current + lastReported
    }
}

struct UsageTrack: View {
    nonisolated static let height: CGFloat = 10
    nonisolated static let dividerOpacity = 0.18

    let window: UsageWindow
    let now: Date

    @State private var width = 0.0

    static func aheadTint(_ window: UsageWindow, now: Date) -> Color? {
        guard window.isAhead(at: now) else { return nil }

        return window.severity(at: now) == .critical ? Color(SyntaxPalette.critical) : Color(SyntaxPalette.warning)
    }

    static func fill(for window: UsageWindow, at now: Date, neutral: Color) -> Color {
        if let tint = aheadTint(window, now: now) { return tint }

        return switch window.severity(at: now) {
        case .normal: neutral
        case .warning: Color(SyntaxPalette.warningFill)
        case .critical: Color(SyntaxPalette.criticalFill)
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.14))
                ForEach(window.dayDividers, id: \.self) { position in
                    Rectangle()
                        .fill(.primary.opacity(Self.dividerOpacity))
                        .frame(width: 1)
                        .offset(x: width * position - 0.5)
                }
                Rectangle()
                    .fill(Self.fill(for: window, at: now, neutral: .primary.opacity(0.92)))
                    .frame(width: width * window.used)
                if window.pace(at: now) > 0 {
                    Capsule()
                        .fill(.primary)
                        .frame(width: 1.5, height: Self.height)
                        .offset(x: min(width * window.pace(at: now), width - 1.5))
                }
            }
            .clipShape(.capsule)
        }
        .frame(height: Self.height)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }
}

private struct UsageWindowSection: View {
    let group: UsageGroup
    let window: UsageWindow
    let now: Date
    let showsHarness: Bool
    let modelName: String?

    var body: some View {
        Section {
            UsageTrack(window: window, now: now)
                .listRowSeparator(.hidden)
                .accessibilityHidden(true)
            LabeledContent("Used", value: "\(window.usedPercent)%")
                .foregroundStyle(UsageTrack.aheadTint(window, now: now) ?? .primary)
            LabeledContent("Pace", value: window.pace(at: now).formatted(.wholePercent))
            LabeledContent("Resets", value: window.resetsAt?.formatted(date: .abbreviated, time: .shortened) ?? "When next used")
        } header: {
            Text([showsHarness ? group.name : nil, modelName, window.title].compactMap(\.self).joined(separator: " "))
        } footer: {
            if let staleSince = group.staleSince {
                Text("Last reported \(staleSince.formatted(.relative(presentation: .named))).")
            }
        }
        .opacity(group.staleSince == nil ? 1 : 0.5)
        .accessibilityElement(children: .combine)
        .accessibilityValue(group.spoken(window, at: now, modelName: modelName))
    }
}

struct UsageSheet: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { timeline in
                let groups = macs.usageGroups(at: timeline.date)
                List {
                    ForEach(groups) { group in
                        let showsHarness = groups.count > 1 || group.kind != .claude
                        ForEach(group.windows) { window in
                            UsageWindowSection(group: group, window: window, now: timeline.date, showsHarness: showsHarness, modelName: group.subtitle)
                        }
                        ForEach(group.alsoTracked, id: \.name) { model in
                            ForEach(model.windows) { window in
                                UsageWindowSection(group: group, window: window, now: timeline.date, showsHarness: showsHarness, modelName: model.name)
                            }
                        }
                    }
                    Section {} footer: {
                        Text("The line on each bar marks how much of the window has passed. Usage past the line is faster than an even pace.")
                    }
                }
                .overlay {
                    if groups.isEmpty {
                        ContentUnavailableView("No Usage Yet", systemImage: "gauge.with.dots.needle.33percent", description: Text("Berth hasn’t read your plan usage."))
                    }
                }
            }
            .navigationTitle("Plan Usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .task(id: macs.clients.map(\.state)) {
                for client in macs.clients where client.state == .connected { client.loadUsage() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
