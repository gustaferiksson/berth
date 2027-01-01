import BerthCore
import BerthUI
import SwiftUI

struct SessionStatusBar: View {
    let model: ConversationModel
    let tab: Tab
    let live: LiveSession?
    let harness: Harness
    let isShell: Bool
    let isWorking: Bool
    let isWaiting: Bool
    let summary: ReviewBranchSummary?

    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let context = model.context

        HStack(spacing: 14) {
            HStack(spacing: 14) {
                if isShell {
                    Label("shell mode", systemImage: "terminal")
                        .fontWeight(.regular)
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(theme.shellAttached)
                        .opacity(0.8)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                Label(URL(filePath: tab.folder).lastPathComponent, systemImage: "folder")
                    .lineLimit(1)
                    .help(MachinePath.display(tab.folder))
                if let summary {
                    HStack(spacing: 5) {
                        Label(summary.branch, systemImage: "arrow.triangle.branch")
                            .foregroundStyle(theme.branch)
                            .lineLimit(1)
                        if summary.ahead > 0 { Text(verbatim: "↑\(summary.ahead)").monospacedDigit().foregroundStyle(.green).layoutPriority(1) }
                        if summary.behind > 0 { Text(verbatim: "↓\(summary.behind)").monospacedDigit().foregroundStyle(.orange).layoutPriority(1) }
                    }
                    .help("\(summary.branch), \(summary.ahead) ahead and \(summary.behind) behind")
                }
                if let mode = model.shownPermissionMode.map(PermissionModeStyle.of) {
                    PermissionModeButton(style: mode, isEnabled: harness.supports(.permissionModes) && live?.status != "waiting", cycle: model.cycleMode)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if let context, let tokens = context.tokens, let window = context.window, window > 0 {
                    ContextButton(context: SessionContext(model: context.model, tokens: tokens, window: window), arrowEdge: .top)
                        .buttonStyle(.plain)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            .foregroundStyle(theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let watch = model.pullRequestWatch {
                Label(watch.title, systemImage: "eye")
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Button("Stop Watching") { Task { await model.stopWatching() } }
                    .buttonStyle(.plain)
                    .disabled(isWaiting || model.isSending || live == nil)
                    .layoutPriority(1)
            }
            if context != nil || !store.handoffTargets(from: tab).isEmpty {
                SessionModelMenu(model: model, harness: harness, context: context, isWorking: isWorking, isWaiting: isWaiting)
                    .layoutPriority(1)
            }
        }
        .labelStyle(StatusLabelStyle())
        .font(.caption)
        .padding(.horizontal, 16)
        .frame(height: 26)
    }
}

private struct StatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}

private struct PermissionModeStyle {
    let title: String
    let symbol: String
    let color: KeyPath<GhosttyTheme, Color>

    private static let ask = Self(title: "Ask", symbol: "checkmark.shield", color: \.secondary)
    private static let known = [
        "auto": Self(title: "Auto", symbol: "chevron.forward.2", color: \.needsYou),
        "plan": Self(title: "Plan", symbol: "pause", color: \.branch),
        "acceptEdits": Self(title: "Accept edits", symbol: "chevron.forward.2", color: \.merged),
        "bypassPermissions": Self(title: "Bypass", symbol: "exclamationmark.shield", color: \.closed),
        "dontAsk": Self(title: "Don’t ask", symbol: "chevron.forward.2", color: \.secondary),
    ]

    static func of(_ mode: String) -> Self {
        known[mode] ?? ask
    }
}

private struct PermissionModeButton: View {
    let style: PermissionModeStyle
    let isEnabled: Bool
    let cycle: () -> Void
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let label = Label(style.title, systemImage: style.symbol).foregroundStyle(theme[keyPath: style.color])

        if isEnabled {
            Button(action: cycle) { label.contentShape(.rect) }
                .buttonStyle(.plain)
                .help("Cycle permission mode (⇧⇥)")
        } else {
            label
                .help("Permission mode")
        }
    }
}

private struct SessionModelMenu: View {
    let model: ConversationModel
    let harness: Harness
    let context: RemoteContext?
    let isWorking: Bool
    let isWaiting: Bool

    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @State private var showsContext = false

    private var handoffTargets: [Agent] {
        store.handoffTargets(from: store.tabs.first { $0.id == model.tabID })
    }

    private var sessionID: String? {
        store.tabs.first { $0.id == model.tabID }?.sessionID
    }

    private var canChange: Bool {
        !isWorking && !isWaiting && !model.isSending
    }

    var body: some View {
        Group {
            if harness.supports(.modelEffortMenu), let context {
                modelMenu(context)
            } else if harness.modelSwitching != nil, let catalog = store.modelCatalog(of: harness.agent, on: model.connection) {
                switchMenu(catalog)
            } else {
                readOnlyMenu
            }
        }
        .accessibilityLabel("Model and effort")
        .popover(isPresented: $showsContext, arrowEdge: .top) { contextPopover }
        .task { await store.loadModelCatalog(for: harness.agent, on: model.connection) }
    }

    private var readOnlyLabel: some View {
        HStack(spacing: 5) {
            if let context {
                Text(modelName(context.model))
                    .foregroundStyle(theme.foreground)
                if let effort = context.effort {
                    Text(effort.capitalized)
                }
                contextUsage(context)
            } else {
                Label("Handoff", systemImage: "arrow.left.arrow.right")
            }
        }
        .lineLimit(1)
        .foregroundStyle(theme.secondary)
    }

    @ViewBuilder
    private func contextUsage(_ context: RemoteContext) -> some View {
        if let tokens = context.tokens, let window = context.window, window > 0 {
            Text((Double(tokens) / Double(window)).formatted(.wholePercent))
        } else if let tokens = context.tokens {
            Text("\(tokenCount(tokens)) tokens")
        }
    }

    @ViewBuilder private var contextButton: some View {
        if context != nil {
            Button("Context", systemImage: "chart.pie") { showsContext = true }
        }
    }

    @ViewBuilder private var handoffSection: some View {
        let targets = handoffTargets
        let moves = sessionID.map(store.moveTargets) ?? []
        if !targets.isEmpty || !moves.isEmpty {
            Divider()
            Section("Handoff") {
                ForEach(targets, id: \.self) { target in
                    Button("Continue in \(target.name)", systemImage: "arrow.left.arrow.right") { store.beginHandoff(from: model.tabID, to: target) }
                }
                ForEach(moves, id: \.self) { target in
                    let action = AppAction.moveTo(target)
                    Button(action.title, systemImage: action.symbol) { store.confirmingMove = sessionID.map { PendingMove(sessionID: $0, target: target) } }
                }
            }
        }
    }

    private var readOnlyMenu: some View {
        Menu {
            contextButton
            handoffSection
            Text("Change the model with /model in \(harness.name)’s terminal")
        } label: { readOnlyLabel }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("Context and handoff")
    }

    private func switchMenu(_ catalog: [HarnessModel]) -> some View {
        let shown = model.shownModelSlug ?? context?.model
        let choice = Binding<String?> {
            shown
        } set: { slug in
            guard let slug else { return }

            Task { await model.chooseModel(slug) }
        }

        return Menu {
            Section("Model") {
                Picker("Model", selection: choice) {
                    ForEach(catalog, id: \.slug) { Text($0.title).tag(Optional($0.slug)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .disabled(!canChange)
            Divider()
            contextButton
            handoffSection
            Text(canChange ? (harness.modelSwitching?.savesDefault == true ? "Also sets the default for new \(harness.name) sessions" : "Changes apply to this session only") : "Available while \(harness.name) is idle")
        } label: {
            HStack(spacing: 5) {
                Text(shown.map { slug in catalog.first { $0.slug == slug }?.title ?? slug } ?? "Model")
                    .foregroundStyle(theme.foreground)
                if let context { contextUsage(context) }
            }
            .lineLimit(1)
            .foregroundStyle(theme.secondary)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .help("Model, context and handoff")
    }

    private func modelMenu(_ context: RemoteContext) -> some View {
        let modelChoice = Binding<ModelChoice?> {
            model.pickedModel ?? ModelChoice(modelID: context.model)
        } set: { choice in
            guard let choice else { return }

            Task { await model.choose(.model(choice)) }
        }
        let effortChoice = Binding<EffortLevel?> {
            model.pickedEffort ?? context.effort.flatMap(EffortLevel.init)
        } set: { level in
            guard let level else { return }

            Task { await model.choose(.effort(level)) }
        }
        let modelTitle = model.pickedModel.flatMap { $0 == .default ? nil : $0.title } ?? modelName(context.model)

        return Menu {
            Section("Model") {
                Picker("Model", selection: modelChoice) {
                    ForEach(ModelChoice.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .disabled(!canChange)
            Section("Effort") {
                Picker("Effort", selection: effortChoice) {
                    ForEach(EffortLevel.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .disabled(!canChange || context.effort == nil && model.pickedEffort == nil)
            Divider()
            Button("Context", systemImage: "chart.pie") { showsContext = true }
            handoffSection
            Text(canChange ? "Changes apply to this session only" : "Available while \(harness.name) is idle")
        } label: {
            HStack(spacing: 5) {
                Text(modelTitle).foregroundStyle(theme.foreground)
                Text(effortChoice.wrappedValue?.title ?? "").foregroundStyle(theme.secondary)
            }
            .lineLimit(1)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .help("Model, effort and context")
    }

    @ViewBuilder private var contextPopover: some View {
        if let context {
            VStack(alignment: .leading, spacing: 6) {
                Text(modelName(context.model))
                    .font(.headline)
                if !harness.supports(.modelEffortMenu), let effort = context.effort {
                    Text(effort.capitalized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let tokens = context.tokens, let window = context.window, window > 0 {
                    ProgressView(value: min(Double(tokens) / Double(window), 1))
                    Text("\(tokenCount(tokens)) of \(tokenCount(window)) tokens, \((Double(tokens) / Double(window)).formatted(.wholePercent)) full")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if let tokens = context.tokens {
                    Text("\(tokenCount(tokens)) tokens in the last request. \(harness.name) doesn’t report this model’s context window.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Context size unknown until \(harness.name) replies")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                sessionCost(context)
            }
            .padding(16)
            .frame(width: 260, alignment: .leading)
        }
    }

    @ViewBuilder
    private func sessionCost(_ context: RemoteContext) -> some View {
        if let usd = context.costUSD {
            Divider()
                .padding(.vertical, 4)
            Text(usd.formatted(.currency(code: "USD")))
                .font(.headline)
            Text(context.isCostPartial == true ? "Session cost so far. Some models have no price, so the real cost is higher." : "Session cost so far")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let added = context.linesAdded, let removed = context.linesRemoved {
                Text("+\(added.formatted()) −\(removed.formatted()) lines changed")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else if harness.agent != .claude {
            Divider()
                .padding(.vertical, 4)
            Text("\(harness.name) doesn’t record a session cost, so the token counts above are all it reports.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func modelName(_ model: String) -> String {
        if let title = store.modelCatalog(of: harness.agent, on: self.model.connection)?.first(where: { $0.slug == model })?.title { return title }
        guard harness.supports(.modelEffortMenu) else { return model }

        return ModelName.display(model)
    }
}
