import SwiftUI

struct TaskCard: View {
    let call: ToolCall
    let sessionID: String
    let live: LiveCall?

    @Environment(RemoteClient.self) private var client
    @State private var isShowingDetail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric private var iconSize: CGFloat = 30

    var body: some View {
        let task = client.activity[sessionID]?.tasks.first { task in
            task.id == call.use.toolID || (call.use.date != nil && task.started == call.use.date && task.title == call.cardTitle)
        }
        let isAgent = call.kind == .agent
        let isError = call.result?.isError == true
        let isRunning = task != nil || (call.result == nil && live != nil)
        let since = task?.started ?? (call.result == nil ? call.use.date : nil)
        let foregroundDuration = call.result?.date.flatMap { end in call.use.date.map { end.timeIntervalSince($0) } }.flatMap { $0 > 0 && !call.isAsyncLaunch && isAgent ? $0 : nil }

        let harness = call.kind == .delegate ? call.use.text.firstMatch(of: /"harness":"([a-z]+)"/).map { "Harness\($0.1.capitalized)" } : nil

        let tint: Color = live == .waiting(call.id) ? .orange : isError ? .red : isAgent ? AgentTint.color(for: task?.title ?? call.cardTitle) : isRunning ? .green : .secondary

        let card = HStack(spacing: 12) {
            Group {
                if let harness {
                    Image(harness)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: live == .waiting(call.id) ? "exclamationmark.circle.fill" : isError ? "xmark.circle" : isAgent ? "person.2" : call.kind == .delegate ? ToolKind.delegate.icon : "terminal")
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tint)
            .frame(width: iconSize, height: iconSize)
            .background(tint.opacity(0.14), in: .rect(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(task?.title ?? call.cardTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if call.kind == .delegate {
                    let text = call.result.map { $0.text.isEmpty || $0.text.hasPrefix("{") ? "Delegated" : $0.text } ?? "Delegating"
                    let prefix = call.cardTitle + "\n"
                    Text(text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(5)
                        .multilineTextAlignment(.leading)
                } else {
                    caption(task: task, isAgent: isAgent, since: since, duration: foregroundDuration)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if isRunning, !reduceMotion, live != .waiting(call.id) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.08)) }
        .contentShape(.rect(cornerRadius: 16))

        if let task {
            Button { isShowingDetail = true } label: { card }
                .buttonStyle(.plain)
                .accessibilityHint("Shows what it is doing")
                .sheet(isPresented: $isShowingDetail) {
                    RunningSheet(sessionID: sessionID, taskID: task.id)
                }
        } else {
            card
                .accessibilityElement(children: .combine)
        }
    }

    private func caption(task: RemoteTask?, isAgent: Bool, since: Date?, duration: TimeInterval?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = since.map { Duration.seconds(max(0, context.date.timeIntervalSince($0)).rounded(.down)) } ?? duration.map { Duration.seconds($0.rounded()) }
            let parts = [
                task?.agentType ?? call.agentType ?? (isAgent ? "Agent" : "Shell"),
                task?.toolCount.map { "\($0) tool \($0 == 1 ? "use" : "uses")" },
                task?.tokens.map { "\($0.formatted(.number.notation(.compactName))) tokens" },
                elapsed?.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)),
            ].compactMap(\.self)
            Text(verbatim: parts.joined(separator: ", "))
                .monospacedDigit()
        }
    }
}

struct TaskCards: View {
    let calls: [ToolCall]
    let sessionID: String
    let liveCall: LiveCall?

    var body: some View {
        VStack(spacing: 8) {
            ForEach(calls) { call in
                TaskCard(call: call, sessionID: sessionID, live: call.id == liveCall?.id ? liveCall : nil)
            }
        }
    }
}

struct ElapsedText: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Duration.seconds(max(0, context.date.timeIntervalSince(since)).rounded(.down)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)))
                .monospacedDigit()
        }
    }
}
