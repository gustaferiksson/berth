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
            for result in DelegatePolicy.results(in: turn.prompt?.text ?? "") {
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
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(results, id: \.delegateId) { result in
                if delegates.hasCard(for: result) {
                    Label(DelegatePolicy.returnedCaption(result), systemImage: "arrow.turn.down.left")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    ConversationDelegateResultCard(result: result)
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
        if let id = decoded?.delegateId ?? live?.state.delegateID, let result = delegates.results[id] {
            ConversationDelegateResultCard(result: result, model: live?.state.model ?? model)
        } else if let live {
            let state = live.state
            ConversationDelegateCardContent(title: state.title, harness: state.agent.harness, harnessName: state.agent.harness.name, model: state.model, status: state.status, startedAt: state.startedAt, settledAt: state.settledAt, question: state.pendingQuestion, reply: state.latestReply) { open(live.tab) }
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
        let open: (() -> Void)? = if let tab { { open(tab.id) } } else if let session { { store.reveal(.agent(session)) } } else { nil }
        return ConversationDelegateCardContent(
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

    private func open(_ tab: Tab.ID) {
        guard let session = store.tabs.first(where: { $0.id == tab })?.sessionID else {
            store.activate(.tab(tab))
            return
        }

        store.reveal(.agent(session))
    }
}

struct ConversationDelegateCardContent: View {
    let title: String
    let harness: Harness?
    let harnessName: String
    var model: String?
    let status: DelegateStatus?
    var startedAt: Date?
    var settledAt: Date?
    var question: String?
    var reply: String?
    var replyLines = 3
    let open: (() -> Void)?

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.conversationIsShown) private var isShown

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                badge
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.headline)
                        .lineLimit(2)
                    caption
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle()
                        .fill(tint)
                        .frame(width: 7, height: 7)
                    Text(verbatim: status?.label ?? "Started")
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tint.opacity(0.14), in: .capsule)
            }
            if status == .waiting, let question {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "questionmark.bubble.fill")
                        .foregroundStyle(theme.needsYou)
                        .accessibilityHidden(true)
                    Text(verbatim: question)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(theme.needsYou.opacity(0.12), in: .rect(cornerRadius: 8))
            } else if let reply {
                Text(verbatim: reply)
                    .font(.callout)
                    .foregroundStyle(theme.foreground.opacity(0.8))
                    .lineLimit(replyLines)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let open {
                Button("Open \(harnessName)", systemImage: "arrow.up.right.square", action: open)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(12)
        .frame(maxWidth: theme.messageWidth, alignment: .leading)
        .background(theme.foreground.opacity(0.06), in: .rect(cornerRadius: 10))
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
        if let startedAt {
            TimelineView(.every(1, paused: !isShown || settledAt != nil)) { context in
                let elapsed = Duration.seconds(max(0, (settledAt ?? context.date).timeIntervalSince(startedAt)).rounded(.down))
                Text(verbatim: (details + [elapsed.formatted(elapsedFormat)]).joined(separator: " · "))
                    .monospacedDigit()
            }
        } else {
            Text(verbatim: details.joined(separator: " · "))
        }
    }

    private var tint: Color {
        switch status {
        case .idle, nil: theme.secondary
        case .failed, .cancelled: theme.closed
        case .waiting: theme.needsYou
        case .starting, .working: theme.unread
        }
    }
}
