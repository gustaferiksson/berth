import SwiftUI

enum UsageMeterStyle: String {
    case grid
    case rings

    static let key = "usageMeterStyle"
    static let showsPercentagesKey = "showsUsagePercentages"
}

extension RemoteClient {
    func usageGroups(at now: Date) -> [UsageGroup] {
        UsageGroup.groups(claude: usage, codex: codexUsage, antigravity: antigravityUsage, at: now)
    }
}

struct UsageCard: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(UsageMeterStyle.key) private var style = UsageMeterStyle.grid
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsPercentages = true

    let open: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            let groups = client.usageGroups(at: now)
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
                Text("Week").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            ForEach(groups) { group in
                GridRow(alignment: .bottom) {
                    UsageLogo(kind: group.kind)
                        .alignmentGuide(.bottom) { $0[VerticalAlignment.center] + UsageTrack.height / 2 }

                    ForEach(0..<2, id: \.self) { column in
                        if let window = column == 0 ? group.session : group.week {
                            VStack(alignment: .trailing, spacing: 2) {
                                if showsPercentages {
                                    Text("\(window.usedPercent)%")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(UsageTrack.aheadTint(window, now: now) ?? .secondary)
                                }
                                UsageTrack(window: window, now: now)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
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
                UsageRing(window: group.week, radius: 19, now: now)
                UsageRing(window: group.session, radius: 13.5, now: now)
                UsageLogo(kind: group.kind)
            }
            .frame(width: 44, height: 44)

            if showsPercentages {
                HStack(spacing: 4) {
                    ForEach(windows.enumerated(), id: \.offset) { index, window in
                        if index > 0 { Text("·") }
                        Text("\(window.usedPercent)%")
                            .foregroundStyle(UsageTrack.aheadTint(window, now: now) ?? .secondary)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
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
            .frame(width: 16, height: 16)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

private struct UsageRing: View {
    let window: UsageWindow?
    let radius: CGFloat
    let now: Date

    var body: some View {
        let pace = window?.pace(at: now) ?? 0
        let lineWidth: CGFloat = 3.5

        ZStack {
            Circle().stroke(.primary.opacity(0.14), lineWidth: lineWidth)
            if pace > 0 {
                Circle()
                    .trim(from: 0, to: pace)
                    .stroke(.primary.opacity(0.3), lineWidth: lineWidth)
            }
            if let window, window.used > 0 {
                Circle()
                    .trim(from: 0, to: window.used)
                    .stroke(UsageTrack.fill(for: window, at: now), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
            if pace > 0 {
                Capsule()
                    .fill(.primary)
                    .frame(width: 8, height: 1.5)
                    .offset(x: radius)
                    .frame(width: 2 * radius, height: 2 * radius)
                    .rotationEffect(.degrees(pace * 360))
            }
        }
        .frame(width: 2 * radius, height: 2 * radius)
        .rotationEffect(.degrees(-90))
    }
}

extension UsageGroup {
    func spoken(_ window: UsageWindow? = nil, at now: Date, modelName: String? = nil) -> String {
        let windows = window.map { [$0] } ?? [session, week].compactMap(\.self)
        let model = (modelName ?? subtitle).map { "\($0) · " } ?? ""
        let current = windows.map { usage in
            let title = window == nil ? "\(usage.title) · " : ""
            let pace = usage.isAhead(at: now) ? ", ahead of pace" : ""
            return "\(title)\(usage.summary(at: now, harness: name))\(pace)"
        }.joined(separator: ". ")
        let lastReported = staleSince.map { ". Last reported \($0.formatted(.relative(presentation: .named)))" } ?? ""
        return model + current + lastReported
    }
}

struct UsageTrack: View {
    nonisolated static let height: CGFloat = 10

    let window: UsageWindow
    let now: Date

    @State private var width = 0.0

    static func aheadTint(_ window: UsageWindow, now: Date) -> Color? {
        guard window.isAhead(at: now) else { return nil }

        return window.severity(at: now) == .critical ? Color(SyntaxPalette.critical) : Color(SyntaxPalette.warning)
    }

    private var isOvershootOnly: Bool {
        window.isAhead(at: now) && window.severity(at: now) == .normal
    }

    static func fill(for window: UsageWindow, at now: Date) -> Color {
        switch window.severity(at: now) {
        case .normal: .primary.opacity(0.55)
        case .warning: Color(SyntaxPalette.warningFill)
        case .critical: Color(SyntaxPalette.criticalFill)
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.14))
                Rectangle()
                    .fill(Self.fill(for: window, at: now))
                    .frame(width: width * (isOvershootOnly ? window.pace(at: now) : window.used))
                if isOvershootOnly {
                    Rectangle()
                        .fill(Color(SyntaxPalette.warningFill).opacity(0.7))
                        .frame(width: width * (window.used - window.pace(at: now)))
                        .offset(x: width * window.pace(at: now))
                }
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
    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { timeline in
                let groups = client.usageGroups(at: timeline.date)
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
            .task(id: client.state) {
                guard client.state == .connected else { return }

                client.loadUsage()
            }
        }
        .presentationDetents([.medium, .large])
    }
}
