import BerthCore
import BerthUI
import SwiftUI

struct ConversationDelegates: Equatable {
    var tabID: Tab.ID?
    var sessionID: String?
    var results: [String: ControlDelegate] = [:]
    var calledIDs: Set<String> = []
    var calledTitles: Set<String> = []

    init() {}

    init(turns: [Turn], tab: Tab) {
        tabID = tab.id
        sessionID = tab.sessionID
        for turn in turns {
            for var result in DelegatePolicy.results(in: turn.prompt?.text ?? "") {
                if result.status == .takenOver { result.summary = results[result.delegateId]?.summary }
                results[result.delegateId] = result
            }
            for case let .cards(calls) in turn.parts {
                for call in calls where call.kind == .delegate {
                    if let id = call.delegate?.delegateId {
                        calledIDs.insert(id)
                    } else if call.result?.isError != true {
                        calledTitles.insert(call.cardTitle)
                    }
                }
            }
        }
    }

    func hasCard(for result: ControlDelegate) -> Bool {
        calledIDs.contains(result.delegateId) || result.title.map(calledTitles.contains) == true
    }
}

extension EnvironmentValues {
    @Entry var conversationDelegates = ConversationDelegates()
}

struct ConversationDelegateWake: View {
    let results: [ControlDelegate]

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.conversationDelegates) private var delegates

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(results.enumerated(), id: \.offset) { _, result in
                if delegates.hasCard(for: result) {
                    Label(DelegatePolicy.returnedCaption(result), systemImage: "arrow.turn.down.left")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ConversationDelegateResultCard(id: "wake:\(result.delegateId)", result: result)
                }
            }
        }
    }
}

struct ConversationDelegateCard: View {
    let call: ToolCall
    let isOpen: Bool

    @Environment(\.conversationDelegates) private var delegates
    @Environment(Store.self) private var store

    var body: some View {
        let decoded = call.delegate
        let live = liveState(delegateID: decoded?.delegateId)
        if live?.state.status.isRunning != true, let id = decoded?.delegateId ?? live?.state.delegateID, let result = delegates.results[id] {
            ConversationDelegateResultCard(id: call.id, result: result, model: live?.state.model ?? model, isTakenOver: live?.state.status == .takenOver, startedAt: live?.state.startedAt, settledAt: live?.state.settledAt)
        } else if let live {
            let state = live.state
            ConversationDelegateCardContent(id: call.id, title: state.title, harness: state.agent.harness, harnessName: state.agent.harness.name, model: state.model, status: state.status, startedAt: state.startedAt, settledAt: state.settledAt, question: state.pendingQuestion, reply: state.latestReply) { store.openDelegate(live.tab) }
        } else {
            recorded(decoded)
        }
    }

    private var harness: String? {
        call.use.text.firstMatch(of: /"harness":"([a-z]+)"/).map { String($0.1) }
    }

    private var model: String? {
        call.use.text.firstMatch(of: /"model":"([^"\\]+)"/).map { String($0.1) }
    }

    private func liveState(delegateID: String?) -> (tab: Tab.ID, state: DelegateState)? {
        if let delegateID {
            return store.delegateStates.first { $0.value.delegateID == delegateID }.map { ($0.key, $0.value) }
        }
        guard call.result?.isError != true, let parent = delegates.tabID else { return nil }

        let harness = harness
        return store.delegateStates.first { _, state in
            state.parentTab == parent && state.title == call.cardTitle && (harness == nil || state.agent.rawValue == harness)
        }.map { ($0.key, $0.value) }
    }

    private func recorded(_ decoded: ControlDelegate?) -> some View {
        let agent = Agent(rawValue: decoded?.harness ?? harness ?? "")
        let isFailed = call.result?.isError == true
        let isStarting = call.result == nil && isOpen
        let status: DelegateStatus? = isStarting ? .starting : isFailed ? .failed : decoded.flatMap { $0.status.isRunning ? nil : $0.status }
        let tab = decoded.flatMap { delegate in store.tabs.first { $0.id.uuidString.lowercased().hasPrefix(delegate.delegateId.lowercased()) } }
        let session = decoded.flatMap { store.sessionID(ofDelegate: $0, parent: delegates.sessionID) }
        let open: (() -> Void)? = if let tab { { store.openDelegate(tab.id) } } else if let session { { store.reveal(.agent(session)) } } else { nil }
        return ConversationDelegateCardContent(
            id: call.id,
            title: decoded?.title ?? call.cardTitle,
            harness: agent?.harness,
            harnessName: agent?.harness.name ?? decoded?.harness ?? "Delegate",
            model: model,
            status: status,
            startedAt: isStarting ? call.use.date : nil,
            settledAt: nil,
            question: decoded?.pendingQuestion,
            reply: isFailed ? call.result?.text : decoded?.summary,
            open: open
        )
    }
}

struct ConversationDelegateCardContent: View {
    let id: String
    let title: String
    let harness: Harness?
    let harnessName: String
    var model: String?
    let status: DelegateStatus?
    var startedAt: Date?
    var settledAt: Date?
    var question: String?
    var reply: String?
    let open: (() -> Void)?

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.conversationIsShown) private var isShown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationExpansion) private var expansion

    var body: some View {
        let state = expansion?.row("delegate:\(id)")
        let isExpanded = state?.isExpanded == true
        let result = (status == .idle || status == .failed || status == .takenOver || status == .cancelled) && reply?.isEmpty == false ? reply : nil
        let chevronSpace = result == nil ? 0.0 : 18
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let open {
                    Button(action: open) { row.padding(.trailing, chevronSpace) }
                        .buttonStyle(PopoverRowButtonStyle(cornerRadius: 16))
                        .accessibilityLabel("Open \(harnessName) for \(title), \(status?.label ?? "Started")")
                        .help("Open \(harnessName)")
                } else {
                    row.padding(.trailing, chevronSpace)
                }
            }
            .overlay(alignment: .trailing) {
                if result != nil {
                    Button(isExpanded ? "Hide result" : "Show result", systemImage: "chevron.right") {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { state?.isExpanded.toggle() }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .help(isExpanded ? "Hide result" : "Show result")
                    .padding(.trailing, 10)
                }
            }
            if isExpanded, let result {
                Text(verbatim: result)
                    .font(.callout)
                    .foregroundStyle(theme.foreground.opacity(0.8))
                    .textSelection(.enabled)
                    .padding([.horizontal, .bottom], 10)
            }
        }
        .background(theme.foreground.opacity(0.05), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(theme.foreground.opacity(0.08)) }
    }

    private var row: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.subheadline.weight(.medium))
                caption
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                Text(verbatim: status?.label ?? "Started")
            }
            .font(.caption.weight(.medium))
            .fixedSize()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var badge: some View {
        Group {
            if let harness {
                Image(harness.asset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: ToolKind.delegate.icon)
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .frame(width: 28, height: 28)
        .background(theme.foreground.opacity(0.08), in: .rect(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var caption: some View {
        let details = [harnessName, model].compactMap(\.self)
        if status == .waiting, let question {
            Text(verbatim: question)
                .foregroundStyle(theme.needsYou)
                .help(question)
        } else if let startedAt {
            TimelineView(.every(1, paused: !isShown || settledAt != nil)) { context in
                let elapsed = Duration.seconds(max(0, (settledAt ?? context.date).timeIntervalSince(startedAt)).rounded(.down))
                HStack(spacing: 6) {
                    Text(verbatim: details.joined(separator: " "))
                    Text(verbatim: elapsed.formatted(elapsedFormat))
                        .monospacedDigit()
                        .opacity(0.7)
                }
            }
        } else {
            Text(verbatim: details.joined(separator: " "))
        }
    }

    private var tint: Color {
        switch status {
        case .idle, .takenOver, nil: theme.secondary
        case .failed, .cancelled: theme.closed
        case .waiting: theme.needsYou
        case .starting, .working: theme.unread
        }
    }
}
